# frozen_string_literal: true

module Incrementally
  class Source
    attr_reader :name, :definitions, :lines

    def initialize(text)
      result = Prism.parse(text)
      raise Unsupported unless result.success?

      statements = result.value.statements.body
      raise Unsupported unless statements.one? && statements.first.is_a?(Prism::ClassNode)

      klass = statements.first
      raise Unsupported if klass.superclass
      raise Unsupported unless klass.constant_path.is_a?(Prism::ConstantReadNode) && klass.body

      @name = klass.name
      @definitions = {}
      @lines = {}
      klass.body.body.each do |node|
        raise Unsupported unless node.is_a?(Prism::DefNode) && !node.receiver

        raise Unsupported if @definitions.key?(node.name)

        @lines[node.name] = node.location.start_line
        @definitions[node.name] = node.location.slice
      end
    end

    def changes_from(previous)
      raise Unsupported unless name == previous.name && definitions.keys == previous.definitions.keys

      definitions.reject { |name, code| previous.definitions[name] == code && previous.lines[name] == lines[name] }
    end
  end
end
