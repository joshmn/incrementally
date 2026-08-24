# frozen_string_literal: true

module Incrementally
  class Registry
    def initialize(roots:, loader: nil, app_root: nil)
      @roots = roots.map { |root| "#{File.expand_path(root)}/" }
      @app_root = "#{File.expand_path(app_root)}/" if app_root
      @loader = loader
      @loaded = {}
      @captures = Captures.new
    end

    def record(target:, path:)
      return unless path.end_with?('.rb') && target.is_a?(Module)
      watched = path.start_with?(*@roots)
      return unless watched || @app_root && path.start_with?(@app_root)

      file = LoadedFile.new(target: target, path: path)
      @captures.record(path, file)
      @loaded[path] = file if watched
    rescue SystemCallError
      @loaded.delete(path)
    end

    def clear
      @loaded.clear
      @captures = Captures.new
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

        raise Unsupported, 'Outside the configured Ruby paths' unless path.start_with?(*@roots) && path.end_with?('.rb')

        previous = @loaded.fetch(path) { raise Unsupported, 'No loaded definition was recorded for this file' }
        current = LoadedFile.new(target: previous.target, path: path)
        pending[path] = current
        next [] if current.source == previous.source

        plan(target: current.target, path: path, previous: previous.source, current: current.source)
      rescue Unsupported => error
        raise error.at(path: path)
      end

      if discover
        references = patches.flat_map(&:references) - autoloads.map(&:name)
        Autoload.missing_files(@loader, references).each do |path|
          autoloads << prepare_autoload(path)
        end
      end

      raise Unsupported, 'Multiple files define the same constant' unless autoloads.map(&:name).uniq.size == autoloads.size

      apply(patches) { autoloads.each(&:register) }
      @loaded.merge!(pending)
      pending.each { |path, file| @captures.record(path, file) }

      return yield(patches, autoloads) if block_given?

      patches.map(&:name)
    end

    private

    def prepare_autoload(path)
      raise Unsupported, 'Outside the configured Ruby paths' unless path.start_with?(*@roots) && path.end_with?('.rb')

      Autoload.new(@loader, path)
    rescue Unsupported => error
      raise error.at(path: path, detail: 'Zeitwerk cannot register this file for autoload')
    end

    def plan(target:, path:, previous:, current:)
      after = Source.new(current, target: target, loaded: @loaded)
      begin
        before = Source.new(previous, target: target, loaded: @loaded)
      rescue Unsupported => error
        raise error.at(previous: true)
      end

      changes = after.changes_from(before)
      scope = after.names.reduce(Object) do |parent, name|
        raise Unsupported, 'The namespace is waiting to be autoloaded' if parent.autoload?(name, false)

        parent.const_get(name, false)
      end

      raise Unsupported, 'The loaded constant no longer matches the file' unless scope.equal?(target) && target.name == after.names.join('::')

      changes.map do |definition|
        patch = Patch.new(
          target: target,
          path: path,
          source: after,
          definition: definition,
          previous: before.definitions[definition.key]
        )
        @captures.check!(patch, before)
        patch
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
