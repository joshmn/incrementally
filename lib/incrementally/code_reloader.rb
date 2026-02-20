# frozen_string_literal: true

module Incrementally
  class CodeReloader
    attr_reader :watcher

    def initialize(watcher:, registry:, integrations: [], &reload)
      @watcher = watcher
      @registry = registry
      @integrations = integrations
      @reload = reload

      ObjectSpace.define_finalizer(self, watcher.finalizer) if watcher.respond_to?(:finalizer)
    end

    def updated?
      watcher.updated? || @integrations.any?(&:updated?)
    end

    def execute
      watcher.clear
      @registry.clear
      @reload.call
    end

    def execute_if_updated
      return false unless updated?

      yield if block_given?
      execute
      true
    end

    def defer
      fallback(:other_watcher, watcher.changes.to_h.keys)
    end

    def reload_incrementally(&prepare)
      changes = watcher.drain
      return fallback(:file_set_changed) unless changes
      return defer if changes.empty? && @integrations.any?(&:updated?)
      return true if changes.empty?
      return fallback(:file_removed, changes.keys) if changes.value?(:removed)

      paths = changes.keys
      added = changes.select { |_, kind| kind == :added }.keys

      if watcher.partial? && paths.size == added.size
        paths |= @registry.modified_paths.select { |path| watcher.watching?(path) }
      end

      changed = patch(paths, added)
    rescue ClassState
      fallback(:class_state, paths)
    rescue Unsupported
      fallback(:unsupported_edit, paths)
    rescue StandardError, ScriptError => error
      fallback(error.class.name, paths || [])
    else
      run_prepare_callbacks(prepare) if changed && prepare
      true
    end

    private

    def run_prepare_callbacks(prepare)
      prepare.call
    rescue StandardError, ScriptError
      watcher.invalidate
      raise
    end

    def patch(paths, added)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)
      callbacks = @integrations.filter_map { |integration| integration.prepare(paths) }

      @registry.update(paths, added: added, discover: watcher.partial?) do |patches, autoloads|
        callbacks.each(&:call)
        next false if patches.empty? && autoloads.empty?

        instrument(paths, patches, autoloads, started)
        true
      end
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
      watcher.invalidate
      ActiveSupport::Notifications.instrument('fallback.incrementally', reason: reason, paths: paths)

      false
    end
  end
end
