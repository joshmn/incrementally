# frozen_string_literal: true

module Incrementally
  class Poller
    def initialize(files, directories = {}, &block)
      raise ArgumentError, 'A block is required' unless block

      @watch_set = WatchSet.new(files: files, directories: directories)
      @block = block
    end

    def updated?
      @watch_set.updated?
    end

    def execute
      @watch_set.clear
      @block.call
    end

    def execute_if_updated
      return false unless updated?

      yield if block_given?
      execute
      true
    end
  end
end
