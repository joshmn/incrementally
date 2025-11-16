# frozen_string_literal: true

module Incrementally
  class LoadedFile
    attr_reader :target, :source

    def initialize(target:, path:)
      @target = target
      @path = path

      File.open(path, 'rb') do |file|
        @stamp = stamp(file.stat)
        @source = file.read
      end
    end

    def modified?
      @stamp != stamp(File.stat(@path))
    end

    private

    def stamp(stat)
      [stat.mtime, stat.size, stat.ino]
    end
  end
end
