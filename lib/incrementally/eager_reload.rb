# frozen_string_literal: true

require 'weakref'

module Incrementally
  class EagerReload
    def initialize(app, controls, watcher)
      @app = WeakRef.new(app)
      @controls = controls
      @watcher = watcher
    end

    def call
      app = @app.__getobj__
      return unless app.initialized?

      app.executor.wrap do
        ActiveSupport::Dependencies.unload_interlock do
          next unless @watcher.eager_reload_pending?
          next if @controls.disabled? || @controls.requested?

          app.reloader.wrap {}
        rescue StandardError, ScriptError
          @watcher.invalidate
          raise
        end
      end
    rescue WeakRef::RefError
      nil
    rescue StandardError, ScriptError => error
      Rails.logger.error("[Incrementally] Eager reload failed (#{error.class}) #{error.message}")
    end
  end
end
