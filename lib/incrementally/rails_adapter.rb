# frozen_string_literal: true

module Incrementally
  class RailsAdapter
    def self.supported?(watcher)
      return true if watcher == ActiveSupport::FileUpdateChecker

      watcher.is_a?(Class) && watcher.name == 'ActiveSupport::EventedFileUpdateChecker'
    end

    def self.install(app:, registry:)
      return unless supported?(app.config.file_watcher)
      return unless app.config.reloading_enabled? && app.config.reload_classes_only_on_change

      hook = Rails::Application::Finisher.initializers.find { |item| item.name == :set_clear_dependencies_hook }
      return unless hook

      app.config.file_watcher = new(app: app, registry: registry, finisher: hook.block.source_location.first)
    end

    def initialize(app:, registry:, finisher:)
      @finisher = finisher
      @app = app
      @registry = registry
      @original = app.config.file_watcher
    end

    def new(files, directories = {}, &callback)
      unless @app.config.file_watcher.equal?(self) && from_finisher?(callback)
        return @original.new(files, directories, &callback)
      end

      @app.config.file_watcher = @original
      return @original.new(files, directories, &callback) unless from_finisher?(@app.reloader.check)

      LogSubscriber.attach_to :incrementally if @app.config.incrementally.log
      watcher = build_watcher(files, directories)
      integrations = @app.config.incrementally.integrations.filter_map { |integration| integration.attach(@app) }
      reloader = CodeReloader.new(watcher: watcher, registry: @registry, integrations: integrations, &callback)
      @app.reloader.check = ReloadCheck.new(reloaders: @app.reloaders, code_reloader: reloader) do
        @app.reloader.prepare!
      end

      reloader
    end

    private

    def from_finisher?(callback)
      callback.is_a?(Proc) && callback.source_location&.first == @finisher
    end

    def build_watcher(files, directories)
      if @original == ActiveSupport::FileUpdateChecker
        WatchSet.new(files: files, directories: directories)
      else
        settings = @app.config.incrementally
        FileEvents.new(files, directories, latency: settings.latency, debounce: settings.debounce)
      end
    end
  end
end
