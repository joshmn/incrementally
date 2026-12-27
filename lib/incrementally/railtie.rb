# frozen_string_literal: true

module Incrementally
  class Railtie < Rails::Railtie
    def self.default_settings
      {
        paths: ['.'],
        prepare_on_reload_only: [],
        log: true,
        shortcut: false,
        eager_reload: false,
        latency: nil,
        debounce: nil
      }
    end

    config.incrementally = ActiveSupport::OrderedOptions.new.update(default_settings)
    config.incrementally.integrations = []

    rake_tasks do
      desc 'Add Incrementally settings to config/environments/development.rb'
      task 'incrementally:install' do
        abort 'Run this task in development.' unless Rails.env.development?

        require 'incrementally/installer'

        Installer.new(Rails.root).install
      end

      desc 'Run a full Rails reload on the next development request'
      task 'incrementally:reload' do
        abort 'Run this task in development.' unless Rails.env.development?

        Controls.new(Rails.root).request
        puts 'Rails will reload the app on the next request.'
      end

      desc 'Turn incremental reloading off or back on in development'
      task 'incrementally:toggle' do
        abort 'Run this task in development.' unless Rails.env.development?

        controls = Controls.new(Rails.root)
        controls.toggle
        puts controls.disabled? ? 'Incremental reloading is off.' : 'Incremental reloading is on.'
      end

      desc 'Compare Rails and Incrementally after editing a temporary Ruby class in development'
      task 'incrementally:benchmark', [:samples] do |_, args|
        require 'incrementally/reload_benchmark'

        ReloadBenchmark.run(args.fetch(:samples, '69'))
      end
    end

    initializer 'incrementally.record', before: :setup_main_autoloader do |app|
      settings = app.config.incrementally

      next unless Rails.env.development? && settings.paths.any?
      next unless app.config.reloading_enabled? && app.config.reload_classes_only_on_change
      next if app.config.allow_concurrency == :unsafe || app.config.eager_load
      next unless settings.eager_reload || RailsAdapter.supported?(app.config.file_watcher)

      if settings.shortcut
        app.config.middleware.insert_before(ActionDispatch::Reloader, Shortcut, app.root, settings.shortcut)
      end

      roots = settings.paths.map { |dir| app.root.join(dir) }
      registry = Registry.new(roots: roots, loader: app.autoloaders.main, app_root: app.root)

      app.autoloaders.main.on_load do |_name, value, path|
        registry.record(target: value, path: path)
      end

      app.config.after_initialize do
        RailsAdapter.install(app: app, registry: registry)
      end
    end
  end
end
