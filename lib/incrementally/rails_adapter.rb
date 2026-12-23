# frozen_string_literal: true

module Incrementally
  class RailsAdapter
    def self.supported?(watcher)
      watcher == ActiveSupport::FileUpdateChecker || evented?(watcher)
    end

    def self.evented?(watcher)
      watcher.is_a?(Class) && watcher.name == 'ActiveSupport::EventedFileUpdateChecker'
    end

    def self.install(app:, registry:)
      return unless app.config.reloading_enabled? && app.config.reload_classes_only_on_change

      if app.config.incrementally.eager_reload && !evented?(app.config.file_watcher)
        raise ArgumentError, 'config.incrementally.eager_reload requires ' \
                             'config.file_watcher = ActiveSupport::EventedFileUpdateChecker. ' \
                             'Install listen and set the watcher in config/environments/development.rb ' \
                             'or turn eager reloading off.'
      end

      return unless supported?(app.config.file_watcher)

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
      patch_reloader = build_patch_reloader
      controls = Controls.new(@app.root)

      @app.reloader.to_run(:around, prepend: true) do |_, run|
        run.call
        controls.complete
      rescue StandardError, ScriptError
        watcher.invalidate
        raise
      end

      @app.reloader.check = ReloadCheck.new(reloaders: @app.reloaders, code_reloader: reloader, controls: controls) do
        patch_reloader.prepare!
      end

      if @app.config.incrementally.eager_reload
        watcher.eager_reload = EagerReload.new(@app, controls, watcher)
      end

      reloader
    end

    private

    def build_patch_reloader
      files = @app.config.incrementally.prepare_on_reload_only
      return @app.reloader if files.empty?

      paths = files.map { |file| File.expand_path(file, @app.root) }
      reloader = Class.new(@app.reloader)

      @app.reloader._prepare_callbacks.each do |callback|
        block = callback.filter
        next unless block.is_a?(Proc) && block.source_location
        next unless paths.include?(File.expand_path(block.source_location.first))

        reloader.skip_callback(:prepare, callback.kind, block)
      end

      reloader
    end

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
