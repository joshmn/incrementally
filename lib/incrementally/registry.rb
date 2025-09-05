# frozen_string_literal: true

module Incrementally

  class Registry
    def initialize(roots:)
      @roots = roots.map { |root| "#{File.expand_path(root)}/" }
      @loaded = {}
    end

    def record(target:, path:)
      return unless path.start_with?(*@roots) && path.end_with?(".rb") && target.is_a?(Module)
      @loaded[path] = [target, File.binread(path)]
    rescue SystemCallError
      @loaded.delete(path)
    end

    def clear
      @loaded.clear
    end

    def update(paths)
      pending = {}
      patches = paths.flat_map do |path|
        target, old = @loaded.fetch(path) { raise Unsupported }
        text = File.binread(path)
        next [] if text == old
        pending[path] = [target, text]
        plan(target: target, path: path, before: Source.new(old), after: Source.new(text))
      end
      apply(patches)
      @loaded.merge!(pending)
      patches.map(&:name)
    end

    private

    def plan(target:, path:, before:, after:)
      changes = after.changes_from(before)
      scope = after.names.reduce(Object) do |parent, name|
        raise Unsupported if parent.autoload?(name, false)
        parent.const_get(name, false)
      end
      raise Unsupported unless scope.equal?(target) && target.name == after.names.join("::")
      changes.map do |definition|
        Patch.new(target: target, path: path, source: after, definition: definition,
          previous: before.definitions.fetch(definition.key))
      end
    end

    def apply(patches)
      applied = []
      patches.each do |patch|
        applied << patch
        patch.apply
      end
    rescue StandardError, ScriptError
      applied.reverse_each(&:restore)
      raise
    end
  end
end
