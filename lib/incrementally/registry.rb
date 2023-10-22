# frozen_string_literal: true

module Incrementally
  class Registry
    def initialize
      @loaded = {}
    end

    def record(target:, path:)
      @loaded[path] = [target, File.read(path)]
    end

    def update(path)
      target, before = @loaded.fetch(path)
      after = File.read(path)
      changes = Incrementally.update(target, before, after, path: path)
      @loaded[path] = [target, after]
      changes
    end
  end
end
