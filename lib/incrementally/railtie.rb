# frozen_string_literal: true

module Incrementally
  class Railtie < Rails::Railtie
    config.incrementally = ActiveSupport::OrderedOptions.new
    config.incrementally.paths = ['.']
    config.incrementally.integrations = []
    config.incrementally.log = true
    config.incrementally.latency = nil
    config.incrementally.debounce = nil

    initializer 'incrementally.record', before: :setup_main_autoloader do |app|
      settings = app.config.incrementally

      next unless Rails.env.development? && settings.paths.any?
      next unless app.config.reloading_enabled? && app.config.reload_classes_only_on_change
      next if app.config.allow_concurrency == :unsafe || app.config.eager_load
      next unless WatcherFactory.supported?(app.config.file_watcher)

      LogSubscriber.attach_to :incrementally if settings.log

      roots = settings.paths.map { |dir| app.root.join(dir) }
      registry = Registry.new(roots: roots, loader: app.autoloaders.main)

      app.autoloaders.main.on_load do |_name, value, path|
        registry.record(target: value, path: path)
      end

      app.config.after_initialize do
        app.config.file_watcher = WatcherFactory.new(app: app, registry: registry)
      end
    end
  end
end
