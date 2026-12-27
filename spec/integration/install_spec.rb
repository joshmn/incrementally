# frozen_string_literal: true

require 'open3'

RSpec.describe 'bin/rails incrementally:install' do
  around do |example|
    Dir.mktmpdir('incrementally-install-') do |root|
      @root = Pathname.new(root).realpath
      @file = @root.join('config/environments/development.rb')
      @file.dirname.mkpath
      @root.join('Rakefile').write("require_relative 'config/application'\nRails.application.load_tasks")
      @root.join('rails').write(<<~RUBY)
        APP_PATH = File.expand_path('config/application', __dir__)
        require 'bundler/setup'
        require 'rails/commands'
      RUBY
      @root.join('config/application.rb').write(<<~RUBY)
        require 'rails'
        require 'incrementally'

        class Fixture < Rails::Application
          config.eager_load = false
          config.logger = Logger.new(File::NULL)
        end
      RUBY
      @root.join('config/environment.rb').write("require_relative 'application'\nRails.application.initialize!")
      example.run
    end
  end

  def rails(*args)
    output, status = Open3.capture2e(RbConfig.ruby, 'rails', *args, chdir: @root)
    expect(status.success?).to be(true), output
    output
  end

  it 'writes the development defaults once and boots without changing the watcher' do
    @file.write("Rails.application.configure do\nend\n")

    expect(rails('incrementally:install')).to include('config/environments/development.rb')
    installed = @file.read
    defaults = Incrementally::Railtie.config.incrementally.except(:integrations)
    expect(installed.scan(/config\.incrementally\.(\w+) = /).flatten).to match_array(defaults.keys.map(&:to_s))
    expect(installed).not_to include('file_watcher', 'integrations')
    expect(rails('incrementally:install')).to include('already')
    expect(@file.read).to eq(installed)

    rails('runner', <<~RUBY)
      config = Rails.application.config
      abort unless config.incrementally.except(:integrations) == #{defaults.to_h.inspect}
      abort unless config.file_watcher == ActiveSupport::FileUpdateChecker
    RUBY
  end

  it 'keeps existing settings and inserts the rest inside the configure block' do
    @file.write(<<~RUBY)
      Rails.application.configure do
        config.file_watcher = ActiveSupport::EventedFileUpdateChecker
        config.incrementally.paths = ['app/models']
        config.incrementally.prepare_on_reload_only << 'config/initializers/permissions.rb'
        if Rails.env.development?
          config.incrementally.log = false
        end
      end

      raise 'the installer booted the app'
    RUBY

    rails('incrementally:install')
    source = @file.read
    expect(source).to include("config.incrementally.paths = ['app/models']", 'config.incrementally.log = false')
    expect(source.scan('config.incrementally.paths').size).to eq(1)
    expect(source.scan('config.incrementally.log').size).to eq(1)
    expect(source.scan('config.incrementally.prepare_on_reload_only').size).to eq(1)
    expect(source).to include("  config.incrementally.debounce = nil\n\n  config.file_watcher = ActiveSupport::EventedFileUpdateChecker")
    expect(source).to end_with("end\n\nraise 'the installer booted the app'\n")
  end

  it 'leaves an unrecognized development file alone' do
    source = "Rails.application.config.eager_load = false\n"
    @file.write(source)
    output, status = Open3.capture2e(RbConfig.ruby, 'rails', 'incrementally:install', chdir: @root)
    expect(status.success?).to be(false)
    expect(output).to include('Rails.application.configure', 'config/environments/development.rb')
    expect(@file.read).to eq(source)
  end
end
