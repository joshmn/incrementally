# frozen_string_literal: true

module Incrementally
  class ReloadCheck
    def initialize(reloaders:, code_reloader:, controls: nil, reloader: nil, &prepare)
      @controls = controls
      @prepare = prepare
      @reloaders = reloaders
      @code_reloader = code_reloader
      @reloader = reloader
      @generation = 0
      @setup = Mutex.new
    end

    def call
      install if @reloader && !@installed

      generation = @generation
      changed = updated
      return false if changed.empty? && !@controls&.changed?

      interlock.start_unloading
      begin
        changed = updated unless generation == @generation
        reload = reload?(changed)
        @generation += 1
        @owner = Thread.current if reload && @reloader
      ensure
        interlock.done_unloading unless @owner == Thread.current
      end

      reload
    end

    def around(run)
      return if !owner? && shared_decision? && !call

      begin
        run.call
        @controls&.complete
      rescue StandardError, ScriptError
        @code_reloader.watcher.invalidate
        raise
      ensure
        release if owner?
      end
    end

    private

    def install
      @setup.synchronize do
        next if @installed

        check = self
        @reloader.to_run(:around, prepend: true) { |_, run| check.around(run) }
        @reloaders.each { |reloader| Views.poll_directories(reloader) }
        @installed = true
      end
    end

    def interlock
      ActiveSupport::Dependencies.interlock
    end

    def owner?
      @owner == Thread.current
    end

    def shared_decision?
      @reloader.instance_variable_get(:@should_reload)
    end

    def release
      @owner = nil
      @reloader.reloaded!
      interlock.done_unloading
    end

    def updated
      @reloaders.select(&:updated?)
    end

    def reload?(changed)
      if (reason = @controls&.reason(changed.any?))
        @code_reloader.force(reason)
        return true
      end

      code, others = changed.partition { |reloader| reloader.equal?(@code_reloader) }
      views, others = others.partition { |reloader| Views.refreshable?(reloader) }

      if others.any?
        @code_reloader.defer(views + others) if code.any?
        return true
      end

      return true if code.any? && !@code_reloader.reload_incrementally(&@prepare)

      views.each(&:execute)
      false
    end
  end
end
