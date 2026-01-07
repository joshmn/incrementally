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
