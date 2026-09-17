# frozen_string_literal: true

module Incrementally
  class ReloadCheck
    def initialize(reloaders:, code_reloader:, controls: nil, &prepare)
      @controls = controls
      @prepare = prepare
      @reloaders = reloaders
      @code_reloader = code_reloader
    end

    def call
      changed = @reloaders.select(&:updated?)
      if (reason = @controls&.reason(changed.any?))
        @code_reloader.force(reason)
        return true
      end

      return false if changed.empty?
      return true unless changed.any? { |reloader| reloader.equal?(@code_reloader) }

      ActiveSupport::Dependencies.unload_interlock do
        if changed.one?
          !@code_reloader.reload_incrementally(&@prepare)
        else
          @code_reloader.defer(changed.reject { |reloader| reloader.equal?(@code_reloader) })
          true
        end
      end
    end
  end
end
