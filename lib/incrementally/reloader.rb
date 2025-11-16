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
      paths = current.keys.select { |file| current[file] != @baseline[file] }
      added = paths.reject { |file| @baseline.key?(file) }
      return fallback(:file_removed) unless current.size == @baseline.size + added.size

      @registry.update(paths, added: added) do |patches, autoloads|
        unless patches.empty? && autoloads.empty?
          ActiveSupport::Notifications.instrument('patch.incrementally', paths: paths, methods: patches.map(&:name),
            autoloads: autoloads.to_h { |entry| [entry.path, entry.name] })
        end
      end
      @baseline = current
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
