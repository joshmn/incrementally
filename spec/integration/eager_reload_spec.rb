# frozen_string_literal: true

require 'open3'

RSpec.describe 'Eager reload configuration' do
  { 'incremental' => 'polling', 'custom' => 'custom' }.each do |mode, watcher|
    it "rejects the #{watcher} watcher at boot" do
      Dir.mktmpdir do |root|
        FileUtils.cp_r(Dir[File.expand_path('../fixtures/*', __dir__)], root)
        FileUtils.mkdir_p(File.join(root, 'config/environments'))
        config = File.join(root, 'config/environments/development.rb')
        File.write(config, 'Rails.application.config.incrementally.eager_reload = true')

        server = File.expand_path('../support/server.rb', __dir__)
        output, status = Open3.capture2e(RbConfig.ruby, server, mode, chdir: root)

        expect(status.success?).to be(false), output
        expect(output).to include('ArgumentError', 'config.incrementally.eager_reload requires',
                                  'config.file_watcher = ActiveSupport::EventedFileUpdateChecker')
      end
    end
  end
end

RSpec.describe 'Reloading before the request' do
  let(:mode) { 'evented_eager' }
  let(:settings) { '' }
  let(:currency) { 'extras/currency.rb' }
  let(:app) do
    Application.new(mode: mode) do |root|
      directory = File.join(root, 'config/initializers')
      FileUtils.mkdir_p(directory)
      File.write(File.join(directory, 'prices.rb'), <<~RUBY)
        #{settings}
        Rails.application.config.to_prepare do
          price = Currency.new.symbol
          File.open('prepared', 'a') { |file| file.puts(price) }
          raise 'invalid price' if price == 'broken'
          Timeout.timeout(8) { sleep(0.005) while File.exist?('pause') }
        end
      RUBY
    end
  end

  def path(name)
    File.join(app.root, name)
  end

  def wait_for(price)
    Timeout.timeout(6) do
      sleep(0.005) until File.readlines(path('prepared'), chomp: true).last == price
    end
  end

  def wait_for_log(message)
    Timeout.timeout(5) do
      sleep(0.01) until app.request('background_logs').any? { |log| log.include?(message) }
    end
  end

  before do
    expect(app.request.fetch('body')).to include('currency' => '$')
    sleep(0.5)
  end

  after do
    FileUtils.rm_f(path('pause'))
    app.close
  end

  it 'patches and prepares once before the next request' do
    app.edit(currency, from: '$', to: 'EUR')
    wait_for('EUR')
    expect(app.request('state')).to include('currency' => 'EUR', 'prepares' => 1, 'unloads' => 0)
    expect(app.request).to include('prepares' => 1, 'unloads' => 0, 'notifications' => [], 'scans' => 0)
  end

  it 'runs the full Rails lifecycle for a structural edit and resumes patching' do
    File.write(path(currency), "class Currency < Object\n  def symbol = 'EUR'\nend\n")
    wait_for('EUR')
    expect(app.request('state')).to include('prepares' => 1, 'unloads' => 1)
    app.edit(currency, from: 'EUR', to: 'JPY')
    wait_for('JPY')
    expect(app.request).to include('prepares' => 2, 'unloads' => 1, 'notifications' => [])
  end

  it 'waits for already running application code before changing a class' do
    reader = Thread.new { app.request('busy') }
    Timeout.timeout(5) { sleep(0.005) until File.exist?(path('reading')) }
    app.edit(currency, from: '$', to: 'EUR')
    expect(reader.value).to include('currency' => '$', 'prepares' => 0)
    wait_for('EUR')
    expect(app.request('state')).to include('currency' => 'EUR', 'prepares' => 1)
  end

  it 'holds requests until prepare finishes and picks up an edit made during prepare' do
    FileUtils.touch(path('pause'))
    app.edit(currency, from: '$', to: 'EUR')
    wait_for('EUR')
    request = Thread.new { app.request }
    sleep(0.1)
    expect(request).to be_alive
    app.edit(currency, from: 'EUR', to: 'JPY')
    FileUtils.rm_f(path('pause'))
    expect(%w[EUR JPY]).to include(request.value.fetch('body').fetch('currency'))
    wait_for('JPY')
    expect(app.request('state')).to include('prepares' => 2, 'unloads' => 0)
  end

  it 'leaves a failed prepare for a full reload on the next request' do
    app.edit(currency, from: '$', to: 'broken')
    wait_for('broken')
    wait_for_log('Eager reload failed (RuntimeError) invalid price')
    expect(app.request).to include('message' => 'invalid price', 'unloads' => 1)
    expect(app.request).to include('message' => 'invalid price', 'unloads' => 2)
    app.edit(currency, from: 'broken', to: 'EUR')
    expect(app.request.fetch('body')).to include('currency' => 'EUR')
  end

  it 'recovers when a full reload hits a syntax error in a class used by prepare' do
    File.write(path(currency), 'class Currency')
    wait_for_log('Eager reload failed (SyntaxError)')
    expect(app.request('wrap')).to include('error' => 'SyntaxError', 'unloads' => 2)
    File.write(path(currency), "class Currency\n  def symbol = 'EUR'\nend\n")
    expect(app.request).to include('body' => include('currency' => 'EUR'), 'unloads' => 3)
  end

  %w[once off].each do |control|
    it "leaves #{control} to the request" do
      FileUtils.mkdir_p(path('tmp/incrementally'))
      marker = path("tmp/incrementally/#{control}")
      FileUtils.touch(marker)
      app.edit(currency, from: '$', to: 'EUR')
      sleep(0.25)
      expect(app.request('state')).to include('currency' => '$', 'prepares' => 0, 'unloads' => 0)
      expect(File.exist?(marker)).to be(true)
      expect(app.request('wait_for_change')).to include('prepares' => 1, 'unloads' => 1)
      expect(File.exist?(marker)).to eq(control == 'off')
    end
  end

  context 'without opting in' do
    let(:mode) { 'evented_tuned' }

    it 'keeps reloading on demand' do
      app.edit(currency, from: '$', to: 'EUR')
      Timeout.timeout(6) { sleep(0.01) until app.request('probe').fetch('updated').first }
      expect(app.request('state')).to include('currency' => '$', 'prepares' => 0)
      expect(app.request).to include('prepares' => 1, 'patches' => [['symbol']])
    end
  end

  context 'with the default Listen timing' do
    let(:mode) { 'evented' }
    let(:settings) { 'Rails.application.config.incrementally.eager_reload = true' }

    it 'registers a new class before a request' do
      File.write(path('extras/exchange.rb'), "class Exchange\n  def self.code = 'EUR'\nend\n")
      wait_for_log('Registered Exchange for autoload')
      expect(app.request('state')).to include('prepares' => 1, 'unloads' => 0)
    end
  end
end
