# frozen_string_literal: true

require 'open3'

RSpec.describe 'bin/rails incrementally:benchmark' do
  around do |example|
    Dir.mktmpdir('benchmark-app-') do |root|
      @root = File.realpath(root)
      FileUtils.mkdir_p(File.join(@root, 'config/environments'))
      FileUtils.mkdir_p(File.join(@root, 'app/models'))
      write('app/models/receipt.rb', 'class Receipt; end')
      write('Rakefile', "require_relative 'config/application'\nRails.application.load_tasks")
      write('rails', <<~RUBY)
        APP_PATH = File.expand_path('config/application', __dir__)
        require 'bundler/setup'
        require 'rails/commands'
      RUBY
      write('config/application.rb', <<~RUBY)
        require 'bundler/setup'
        require 'rails'
        require 'action_controller/railtie'
        require 'incrementally'

        class Fixture < Rails::Application
          config.load_defaults(Rails.gem_version.segments.first(2).join('.'))
          config.eager_load = false
          config.logger = Logger.new(File::NULL)
          config.to_prepare do
            File.open('prepared', 'a') { |file| file.puts IncrementallyBenchmarkProbe.method(:value).source_location.first }
          end
        end
      RUBY
      write('config/environment.rb', <<~RUBY)
        require_relative 'application'
        Rails.application.initialize!
        Rails.application.reloader.after_class_unload do
          File.open('unloads', 'a') { |file| file.puts 'reload' }
        end
      RUBY
      example.run
    end
  end

  def write(path, text)
    File.write(File.join(@root, path), text)
  end

  def command(task)
    Open3.capture2e(RbConfig.ruby, 'rails', task, chdir: @root)
  end

  it 'queues a full reload and toggles the switch without booting or consuming either marker' do
    directory = File.join(@root, 'tmp/incrementally')
    output, status = command('incrementally:reload')
    expect(status.success?).to be(true), output
    expect(File.file?(File.join(directory, 'once'))).to be(true)
    output, status = command('incrementally:benchmark[1]')
    expect(status.success?).to be(false)
    expect(output).to include('pending')
    output, status = command('incrementally:toggle')
    expect(status.success?).to be(true), output
    expect(output).to include('off')
    expect(File.file?(File.join(directory, 'off'))).to be(true)
    output, status = command('incrementally:benchmark[1]')
    expect(status.success?).to be(false)
    expect(output).to include('incrementally:toggle')
    output, status = command('incrementally:toggle')
    expect(status.success?).to be(true), output
    expect(output).to include('is on')
    expect(Dir.children(directory)).to eq(['once'])
    expect(File.exist?(File.join(@root, 'prepared'))).to be(false)
  end

  it 'compares the reloaders with the default sample count and removes the temporary class' do
    output, status = command('incrementally:benchmark')

    expect(status.success?).to be(true), output
    expect(output).to include('Timing 69 edits', 'Median', 'p95', 'No edit')
    expect(output).to match(/^Rails +\d+\.\d+ ms/)
    expect(output).to match(/^Incrementally +\d+\.\d+ ms/)
    expect(File.readlines(File.join(@root, 'unloads')).size).to eq(69 + 2)
    files = File.readlines(File.join(@root, 'prepared'), chomp: true)
    expect(files.size).to eq(2 * (1 + 2 + 69))
    expect(files.uniq.size).to eq(1)
    expect(File.exist?(files.first)).to be(false)
    expect(File.read(File.join(@root, 'app/models/receipt.rb'))).to eq('class Receipt; end')
  end

  it 'accepts a sample count and waits for the evented watcher with restricted paths' do
    write('config/environments/development.rb', <<~RUBY)
      Rails.application.configure do
        config.file_watcher = ActiveSupport::EventedFileUpdateChecker
        config.incrementally.eager_reload = true
        config.incrementally.paths = ['app/models']
      end
    RUBY
    output, status = command('incrementally:benchmark[2]')

    expect(status.success?).to be(true), output
    expect(output).to include('Timing 2 edits')
    expect(File.readlines(File.join(@root, 'unloads')).size).to eq(4)
  end

  it 'refuses to report timings when the gem is disabled' do
    write('config/environments/development.rb', 'Rails.application.config.incrementally.paths = []')
    output, status = command('incrementally:benchmark[1]')

    expect(status.success?).to be(false)
    expect(output).to include('Incrementally is disabled')
    expect(output).not_to include('p95')
  end

  it 'rejects invalid counts before booting the app' do
    output, status = command('incrementally:benchmark[0]')

    expect(status.success?).to be(false)
    expect(output).to include('positive number')
    expect(File.exist?(File.join(@root, 'prepared'))).to be(false)
  end
end
