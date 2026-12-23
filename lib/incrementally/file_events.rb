# frozen_string_literal: true

module Incrementally
  class FileEvents < ActiveSupport::EventedFileUpdateChecker::Core
    attr_writer :eager_reload

    def initialize(files, directories, latency: nil, debounce: nil)
      @options = {}
      @options[:latency] = seconds(latency, :latency) unless latency.nil?
      @options[:wait_for_delay] = 0 unless debounce.nil?
      @debounce = seconds(debounce, :debounce) unless debounce.nil?
      @pending = {}
      @reported = false
      @events_lock = Mutex.new

      super(files, directories)
    end

    def start
      return super if @options.empty?

      normalize_dirs!
      @dtw, @missing = [*@dtw, *@missing].partition(&:exist?)
      @listener = @dtw.any? ? Listen.to(*@dtw, **@options, &method(:changed)) : nil
      @listener&.start
      @listener&.wait_for_state(:processing_events)
    end

    def stop
      super
      return unless @worker

      @events_lock.synchronize do
        @worker = nil
        @wake.signal
      end
    end

    def changed(modified, added, removed)
      changes = {}
      modified.each { |file| changes[file] = :modified if watching?(file) }
      removed.each { |file| changes[file] = :removed if watching?(file) }
      added.each { |file| changes[file] = :added if watching?(file) }

      return if changes.empty?

      @events_lock.synchronize do
        return unless @pending

        @pending.merge!(changes) { |_, previous, current| current == :modified ? previous : current }
        @ready_at = now + @debounce if @debounce && !@reported
        schedule if @eager_reload
      end
    rescue SystemCallError
      invalidate
    end

    def updated?
      if restart?
        thread_safely(&:restart)
        invalidate
      end

      @events_lock.synchronize { @reported = ready? }
    end

    def eager_reload_pending?
      @events_lock.synchronize { @worker == Thread.current && @pending && ready? }
    end

    def partial?
      true
    end

    def changes
      @events_lock.synchronize { @pending.dup }
    end

    def drain
      @events_lock.synchronize do
        return {} unless ready?

        batch = @pending
        @pending = {}
        @reported = false
        batch
      end
    end

    def invalidate
      @events_lock.synchronize { @pending = nil }
    end

    def clear
      @events_lock.synchronize do
        @pending = {}
        @reported = false
      end
    end

    private

    def schedule
      @scheduled = true
      return if @worker&.alive?

      @wake ||= ConditionVariable.new
      @worker = Thread.new do
        Thread.current.name = 'incrementally'
        @eager_reload.call while next_batch?
      end
    end

    def next_batch?
      @events_lock.synchronize do
        while @worker == Thread.current && @scheduled && @pending&.any?
          delay = @ready_at ? @ready_at - now : 0
          if delay <= 0
            @scheduled = false
            return true
          end

          @wake.wait(@events_lock, delay)
        end

        @worker = nil if @worker == Thread.current
        false
      end
    end

    def ready?
      @pending.nil? || (@pending.any? && (!@ready_at || now >= @ready_at))
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def seconds(value, name)
      return value.to_f if value.is_a?(Numeric) && value.real? && value.to_f.finite? && value >= 0

      raise ArgumentError, "config.incrementally.#{name} must be a non-negative number of seconds"
    end
  end
end
