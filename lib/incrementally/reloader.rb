# frozen_string_literal: true

module Incrementally
  class Reloader
    def initialize(app:, registry:, watch:, signal:, &callback)
      @app = app
      @registry = registry
      @watch = watch
      @signal = signal
      @callback = callback
      @baseline = @watch.snapshot if @watch
      @integrations = app.config.incrementally.integrations.filter_map { |integration| integration.attach(app) }

      ObjectSpace.define_finalizer(self, signal.finalizer) if signal
    end

    def execute
      @signal&.clear
      @registry.clear
      @baseline = @watch.snapshot if @watch
      @callback.call
    end

    def execute_if_updated
      return false unless updated?

      yield if block_given?
      execute
      true
    end

    def updated?
      return evented_update? if @signal

      baseline = @baseline
      current = @watch.snapshot

      return integration_update? if baseline == current

      ActiveSupport::Dependencies.unload_interlock do
        current = @watch.snapshot unless baseline.equal?(@baseline)
        reload_required?(current)
      end
    rescue SystemCallError => error
      fallback(error.class.name)
    end

    private

    def integration_update?
      @integrations.any?(&:updated?) && fallback(:other_watcher)
    end

    def evented_update?
      return integration_update? unless @signal.updated?

      ActiveSupport::Dependencies.unload_interlock do
        changes = @signal.drain
        next fallback(:file_set_changed) unless changes
        next false if changes.empty?
        next fallback(:file_removed, changes.keys) if changes.value?(:removed)

        added = changes.select { |_, kind| kind == :added }.keys
        paths = changes.keys

        if paths.size == added.size
          paths |= @registry.modified_paths.select { |path| @signal.watching?(path) }
        end

        patch(paths, added)
      end
    end

    def reload_required?(current)
      return false if current == @baseline

      paths = current.keys.select { |file| current[file] != @baseline[file] }
      added = paths.reject { |file| @baseline.key?(file) }

      if current.size != @baseline.size + added.size
        return fallback(:file_removed, @baseline.keys - current.keys)
      end

      return true if patch(paths, added)

      @baseline = current
      false
    end

    def patch(paths, added)
      if @app.reloaders.any? { |checker| !checker.equal?(self) && checker.updated? }
        return fallback(:other_watcher, paths)
      end

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)
      callbacks = @integrations.filter_map { |integration| integration.prepare(paths) }

      @registry.update(paths, added: added, discover: !@signal.nil?) do |patches, autoloads|
        callbacks.each(&:call)
        instrument(paths, patches, autoloads, started) unless patches.empty? && autoloads.empty?
      end

      false
    rescue ClassState
      fallback(:class_state, paths)
    rescue Unsupported
      fallback(:unsupported_edit, paths)
    rescue StandardError, ScriptError => error
      fallback(error.class.name, paths)
    end

    def instrument(paths, patches, autoloads, started)
      ActiveSupport::Notifications.instrument(
        'patch.incrementally',
        paths: paths | autoloads.map(&:path),
        methods: patches.map(&:name),
        changes: patches.group_by(&:path).transform_values { |group| group.map(&:label) },
        autoloads: autoloads.to_h { |entry| [entry.path, entry.name] },
        duration_ms: Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond) - started
      )
    end

    def fallback(reason, paths = [])
      @signal&.invalidate
      ActiveSupport::Notifications.instrument('fallback.incrementally', reason: reason, paths: paths)

      true
    end
  end
end
