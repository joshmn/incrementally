# frozen_string_literal: true

module Incrementally
  class WatchSet
    def initialize(files:, directories:)
      @files = files.map { |file| File.expand_path(file) }

      @patterns = directories.flat_map do |directory, extensions|
        next [] if directory.to_s.start_with?(*Gem.path)

        suffixes = Array(extensions).map { |ext| "*.#{ext}" }
        suffixes = ['*'] if suffixes.empty?

        suffixes.map { |suffix| File.join(File.expand_path(directory), '**', suffix) }
      end

      @lock = Mutex.new
      clear
    end

    def partial?
      false
    end

    def updated?
      @lock.synchronize do
        return true unless @baseline

        current = snapshot
        return false if @pending.nil? && current == @baseline

        @pending = current
        true
      end
    rescue SystemCallError
      invalidate
      true
    end

    def changes
      @lock.synchronize { diff }
    end

    def drain
      @lock.synchronize do
        changes = diff
        @baseline = @pending if @pending
        @pending = nil
        changes
      end
    end

    def invalidate
      @lock.synchronize do
        @baseline = nil
        @pending = nil
      end
    end

    def clear
      @lock.synchronize do
        @baseline = snapshot
        @pending = nil
      end
    end

    private

    def diff
      return unless @baseline
      return {} unless @pending

      changes = {}

      @pending.each do |path, stamp|
        next if @baseline[path] == stamp

        changes[path] = @baseline.key?(path) ? :modified : :added
      end

      (@baseline.keys - @pending.keys).each { |path| changes[path] = :removed }
      changes
    end

    def snapshot
      files = @files + Dir.glob(@patterns, sort: false)

      files.each_with_object({}) do |file, state|
        stat = File.stat(file)
        state[file] = [stat.mtime, stat.size, stat.ino] if stat.file?
      rescue Errno::ENOENT
        next
      end
    end
  end
end
