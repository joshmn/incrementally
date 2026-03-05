# frozen_string_literal: true

module Incrementally
  class Registry
    def initialize(roots:, loader: nil)
      @roots = roots.map { |root| "#{File.expand_path(root)}/" }
      @loader = loader
      @loaded = {}
    end

    def record(target:, path:)
      return unless path.start_with?(*@roots) && path.end_with?('.rb') && target.is_a?(Module)

      @loaded[path] = LoadedFile.new(target: target, path: path)
    rescue SystemCallError
      @loaded.delete(path)
    end

    def clear
      @loaded.clear
    end

    def modified_paths
      @loaded.filter_map { |path, file| path if file.modified? }
    end

    def update(paths, added: [], discover: false)
      pending = {}
      autoloads = []

      patches = paths.flat_map do |path|
        if added.include?(path) && !@loaded.key?(path)
          entry = prepare_autoload(path)
          autoloads << entry unless entry.registered?
          next []
        end

        previous = @loaded.fetch(path) { raise Unsupported }
        current = LoadedFile.new(target: previous.target, path: path)
        pending[path] = current
        next [] if current.source == previous.source

        plan(target: current.target, path: path, previous: previous.source, current: current.source)
      end

      if discover
        references = patches.flat_map(&:references) - autoloads.map(&:name)
        Autoload.missing_files(@loader, references).each do |path|
          autoloads << prepare_autoload(path)
        end
      end

      raise Unsupported unless autoloads.map(&:name).uniq.size == autoloads.size

      apply(patches) { autoloads.each(&:register) }
      @loaded.merge!(pending)

      return yield(patches, autoloads) if block_given?

      patches.map(&:name)
    end

    private

    def prepare_autoload(path)
      raise Unsupported unless path.start_with?(*@roots) && path.end_with?('.rb')

      Autoload.new(@loader, path)
    end

    def plan(target:, path:, previous:, current:)
      before = Source.new(previous, target: target)
      after = Source.new(current, target: target)
      changes = after.changes_from(before)
      scope = after.names.reduce(Object) do |parent, name|
        raise Unsupported if parent.autoload?(name, false)

        parent.const_get(name, false)
      end

      raise Unsupported unless scope.equal?(target) && target.name == after.names.join('::')

      changes.map do |definition|
        Patch.new(
          target: target,
          path: path,
          source: after,
          definition: definition,
          previous: before.definitions[definition.key]
        )
      end
    end

    def apply(patches)
      applied = []

      patches.each do |patch|
        applied << patch
        patch.apply
      end

      yield
    rescue StandardError, ScriptError
      applied.reverse_each(&:restore)
      raise
    end
  end
end
