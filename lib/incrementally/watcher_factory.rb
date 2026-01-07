# frozen_string_literal: true

module Incrementally
  class WatcherFactory
    def self.supported?(watcher)
      return true if watcher == ActiveSupport::FileUpdateChecker

      watcher.is_a?(Class) && watcher.name == 'ActiveSupport::EventedFileUpdateChecker'
    end

    def initialize(app:, registry:)
      @app = app
      @registry = registry
      @original = app.config.file_watcher
    end

    def new(files, directories = {}, &callback)
      unless @app.config.file_watcher.equal?(self) && [files, directories] == @app.watchable_args
        return @original.new(files, directories, &callback)
      end

      @app.config.file_watcher = @original

      if @original == ActiveSupport::FileUpdateChecker
        watch = WatchSet.new(files: files, directories: directories)
      else
        settings = @app.config.incrementally
        signal = FileEvents.new(files, directories, latency: settings.latency, debounce: settings.debounce)
      end

      Reloader.new(app: @app, registry: @registry, watch: watch, signal: signal, &callback)
    end
  end
end
