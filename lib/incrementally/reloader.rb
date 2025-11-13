# frozen_string_literal: true

module Incrementally

  class Reloader
    def initialize(app:, registry:)
      @app = app
      @registry = registry
      @code_watcher = app.reloaders.last
      files, directories = app.watchable_args
      @watch = WatchSet.new(files: files, directories: directories)
      @baseline = @watch.snapshot
    end

    def install
      @app.reloader.check = method(:call)
      @app.reloader.before_class_unload(&method(:reset))
    end

    def reset(*)
      @registry.clear
      @baseline = @watch.snapshot
    end

    def call
      return true if other_updates?
      baseline = @baseline
      current = @watch.snapshot
      return false if baseline == current

      ActiveSupport::Dependencies.unload_interlock do
        current = @watch.snapshot unless baseline.equal?(@baseline)
        other_updates? || reload_required?(current)
      end
    rescue SystemCallError
      true
    end

    private

    def other_updates?
      @app.reloaders.any? { |checker| !checker.equal?(@code_watcher) && checker.updated? }
    end

    def reload_required?(current)
      return false if current == @baseline
      return fallback(:file_set_changed) unless current.size == @baseline.size
      paths = current.keys.select { |file| current[file] != @baseline[file] }
      return fallback(:file_set_changed) if paths.any? { |file| !@baseline.key?(file) }

      methods = @registry.update(paths)
      @baseline = current
      ActiveSupport::Notifications.instrument("patch.incrementally", paths: paths, methods: methods) unless methods.empty?
      false
    rescue ClassState
      Rails.logger.info { "[Incrementally] Full Rails reload (class state) #{paths.map { |path| path.delete_prefix("#{Rails.root}/") }.join(', ')}" }
      ActiveSupport::Notifications.instrument("fallback.incrementally", reason: :class_state, paths: paths)
      true
    rescue Unsupported
      fallback(:unsupported_edit)
    rescue StandardError, ScriptError => error
      fallback(error.class.name)
    end

    def fallback(reason)
      Rails.logger.debug { "[Incrementally] Standard reload (#{reason})" }
      ActiveSupport::Notifications.instrument("fallback.incrementally", reason: reason)
      true
    end
  end
end
