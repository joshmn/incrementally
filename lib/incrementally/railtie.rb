# frozen_string_literal: true

module Incrementally

  class Railtie < Rails::Railtie
    config.incrementally = ActiveSupport::OrderedOptions.new
    config.incrementally.paths = ['.']

    initializer "incrementally.record", before: :setup_main_autoloader do |app|
      settings = app.config.incrementally
      next unless Rails.env.development? && settings.paths.any?
      next unless app.config.reloading_enabled? && app.config.reload_classes_only_on_change
      next if app.config.allow_concurrency == :unsafe || app.config.eager_load
      next unless app.config.file_watcher == ActiveSupport::FileUpdateChecker

      roots = settings.paths.map { |dir| app.root.join(dir) }
      registry = Registry.new(roots: roots, loader: app.autoloaders.main)
      settings.registry = registry
      app.autoloaders.main.on_load do |_name, value, path|
        registry.record(target: value, path: path)
      end
    end

    initializer "incrementally.install", after: :set_clear_dependencies_hook do |app|
      registry = app.config.incrementally.registry
      next unless registry
      next unless app.reloaders.last.instance_of?(ActiveSupport::FileUpdateChecker)
      next unless app.reloaders[-2].equal?(app.routes_reloader)

      Reloader.new(app: app, registry: registry).install
    end
  end
end
