# frozen_string_literal: true

module Incrementally
  class Autoload
    attr_reader :name, :path

    class << self
      def missing_files(loader, references)
        missing = references.uniq.select { |name| missing?(name) }
        return [] if missing.empty?

        raise Unsupported, 'Zeitwerk cannot list expected constant paths' unless loader.respond_to?(:all_expected_cpaths)

        loader.all_expected_cpaths.filter_map do |path, name|
          next unless missing.include?(name)

          raise Unsupported.new('Expected a new Ruby file', path: path) unless path.end_with?('.rb')

          path
        end
      end

      def pending?(loader, path)
        return false unless loader.respond_to?(:cpath_expected_at)

        name = loader.cpath_expected_at(path)
        return false unless name

        parts = name.split('::')
        constant = parts.pop
        parent = parts.reduce(Object) do |scope, part|
          return false unless scope.is_a?(Module)
          return true if scope.autoload?(part, false)
          return false unless scope.const_defined?(part, false)

          scope.const_get(part, false)
        end

        parent.is_a?(Module) && parent.autoload?(constant, false) == path
      rescue Zeitwerk::Error
        false
      end

      private

      def missing?(name)
        return false unless name.match?(/\A[A-Z]\w*(?:::[A-Z]\w*)*\z/)

        parts = name.split('::')
        constant = parts.pop
        parent = parts.reduce(Object) do |scope, part|
          return false unless scope.is_a?(Module) && scope.const_defined?(part, false)
          return false if scope.autoload?(part, false)

          scope.const_get(part, false)
        end

        parent.is_a?(Module) && !parent.const_defined?(constant, false)
      end
    end

    def initialize(loader, path)
      raise Unsupported unless defined?(Zeitwerk::Cref)
      raise Unsupported unless loader.respond_to?(:cpath_expected_at) && loader.reloading_enabled?

      @register = %i[visit_file autoload_file].find { |method| loader.respond_to?(method, true) }
      raise Unsupported unless @register && loader.method(@register).arity == 2

      @loader = loader
      @path = path
      @name = loader.cpath_expected_at(path)

      raise Unsupported, 'Zeitwerk has no constant path for this file' unless name

      source = Source.new(File.binread(path))
      raise Unsupported, "Zeitwerk expected this file to define #{name}" unless source.names.join('::') == name

      parts = name.split('::')
      constant = parts.pop.to_sym
      parent = parts.reduce(Object) do |scope, part|
        raise Unsupported, 'The parent namespace is not loaded' if scope.autoload?(part, false) || !scope.const_defined?(part, false)

        scope.const_get(part, false)
      end

      raise Unsupported unless parent.is_a?(Module) && !parent.frozen?

      @reference = Zeitwerk::Cref.new(parent, constant)
      raise Unsupported, "#{name} already exists" if parent.const_defined?(constant, false) && !registered?
    end

    def registered?
      @reference.autoload? == path
    end

    def register
      @loader.send(@register, @reference, path)
      raise Unsupported.new("Zeitwerk did not register #{name}", path: path) unless registered?
    end
  end
end
