# frozen_string_literal: true

module Incrementally
  class Railtie < Rails::Railtie
    config.incrementally = ActiveSupport::OrderedOptions.new
    config.incrementally.paths = ['.']
    config.incrementally.integrations = []
    config.incrementally.prepare_on_reload_only = []
    config.incrementally.log = true
    config.incrementally.latency = nil
    config.incrementally.debounce = nil

    rake_tasks do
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
      next unless RailsAdapter.supported?(app.config.file_watcher)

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
