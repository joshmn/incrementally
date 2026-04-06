# frozen_string_literal: true

module Incrementally
  class Source
    attr_reader :names, :definitions, :structure, :headers, :directive

    def initialize(text, target: nil)
      file = ParsedFile.new(text)
      @directive = file.directive
      @heredocs = file.heredocs
      @target = target
      @names = []
      @headers = []
      @definitions = {}
      @accessors = []
      @constants = []
      @structure = Structure.new
      @visibility = :public

      parse_scope(file.statements)
      if @heredocs.any?
        raise Unsupported.new('The heredoc extends outside a method definition', line: @heredocs.first.start_line)
      end

      @declarations.check_conflicts!(definitions) if @declarations
      @concern.check!(definitions) if @concern
      raise Unsupported, 'An accessor and a method have the same name' if @accessors.any? { |name| definitions.key?([false, name]) }
    end

    def changes_from(previous)
      raise Unsupported, 'The frozen_string_literal directive changed' unless directive == previous.directive
      structure.check!(previous.structure)

      previous.definitions.each do |key, original|
        current = definitions[key]
        unless current
          raise Unsupported.new("#{original.name} was removed or renamed", line: original.line).at(previous: true)
        end

        if current.visibility != original.visibility
          raise Unsupported.new("The visibility of #{current.name} changed", line: current.line)
        end
      end

      changes = definitions.filter_map do |key, definition|
        definition unless definition.same_as?(previous.definitions[key])
      end

      if changes.any?
        check_class_state!
        previous.check_class_state!(previous: true)
      end

      changes
    end

    def class_state?
      definitions.each_value.any?(&:class_state?)
    end

    protected

    def check_class_state!(previous: false)
      method = definitions.each_value.find(&:class_state?)
      return unless method

      raise ClassState.new("#{method.name} accesses state that may survive the edit", line: method.state_line).at(previous: previous)
    end

    private

    def parse_scope(statements)
      unless statements.body.one?
        extra = statements.body[1]
        raise Unsupported.new('Expected a single class or module', line: extra&.location&.start_line)
      end

      node = statements.body.first
      unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
        raise Unsupported.new('Expected a class or module', line: node.location.start_line)
      end

      names = constant_names(node.constant_path)
      @names.concat(names)
      @headers << "#{node.is_a?(Prism::ClassNode) ? 'class' : 'module'} #{names.join('::')}"
      superclass = node.superclass if node.is_a?(Prism::ClassNode)
      structure.record(node, :scope, headers.last, superclass&.slice)

      return unless node.body
      raise Unsupported, 'Unsupported class or module body' unless node.body.is_a?(Prism::StatementsNode)

      nested = node.body.body.first
      return parse_scope(node.body) if nested.is_a?(Prism::ModuleNode) || nested.is_a?(Prism::ClassNode)

      @module_scope = node.is_a?(Prism::ModuleNode)
      node.body.body.each { |item| parse_member(item) }
    end

    def constant_names(node)
      parts = node.full_name_parts
      raise Unsupported, 'The class or module name is absolute' if parts.first.empty?

      parts
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
      raise Unsupported, 'The class or module name is dynamic'
    end

    def parse_member(item)
      case item
      when Prism::DefNode
        record_method(item, visibility: @visibility)
      when Prism::ModuleNode
        parse_class_methods(item)
      when Prism::CallNode
        parse_call(item)
      when Prism::ConstantWriteNode
        raise Unsupported, "#{item.name} is not a known immutable value" unless immutable?(item.value)

        @constants << item.name
        structure.record(item, :constant, item.name, item.slice)
      else
        kind = item.type.to_s.delete_suffix('_node').tr('_', ' ')
        raise Unsupported, "Unsupported #{kind} in the class or module body"
      end
    rescue Unsupported => error
      raise error.at(line: item.location.start_line, detail: 'Unsupported method definition')
    end

    def record_method(item, visibility:, class_methods: nil)
      definition = Definition.new(item, visibility: visibility, class_methods: class_methods)
      raise Unsupported, "#{item.name} is defined more than once" if definitions.key?(definition.key)

      definitions[definition.key] = definition
      @heredocs.reject! do |location|
        item.location.start_offset <= location.start_offset && location.end_offset <= item.location.end_offset
      end
    end

    def parse_class_methods(item)
      raise Unsupported, 'Expected a concern with class methods' unless @concern

      structure.record(item, :call, :class_methods, item.type)
      @concern.each_method(item) do |node, visibility, kind|
        record_method(node, visibility: visibility, class_methods: kind)
      end
    end

    def parse_call(item)
      raise Unsupported if item.receiver

      if %i[private protected public].include?(item.name) && !item.arguments && !item.block
        @visibility = item.name
        return
      end

      if item.name == :extend && @module_scope
        raise Unsupported, 'Multiple extensions can change method lookup' if @concern

        @concern = Concern.new(target: @target, extension: item)
      elsif item.name == :class_methods && @concern
        return parse_class_methods(item)
      elsif %i[attr_reader attr_writer attr_accessor].include?(item.name)
        raise Unsupported if item.block || !item.arguments&.arguments&.all?(Prism::SymbolNode)

        item.arguments.arguments.each do |argument|
          name = argument.unescaped
          @accessors << name.to_sym unless item.name == :attr_writer
          @accessors << "#{name}=".to_sym unless item.name == :attr_reader
        end
      else
        @declarations ||= RailsDeclarations.new(@target, @constants)
        @declarations.record(item)
      end

      structure.record(item, :call, item.name, @visibility, item.slice)
    rescue Unsupported => error
      detail = case item.name
      when :include, :extend, :prepend
        "#{item.name} can change method lookup or retain an old method"
      when :alias_method
        'alias_method can retain the previous implementation'
      else
        "Cannot patch files that call #{item.name} at class level"
      end

      raise error.at(detail: detail)
    end

    def immutable?(node, frozen: false)
      case node
      when Prism::IntegerNode, Prism::SymbolNode, Prism::FloatNode, Prism::RegularExpressionNode,
           Prism::TrueNode, Prism::FalseNode, Prism::NilNode
        true
      when Prism::RangeNode
        node.left.is_a?(Prism::IntegerNode) && node.right.is_a?(Prism::IntegerNode)
      when Prism::StringNode
        frozen || directive == 'true'
      when Prism::CallNode
        node.name == :freeze && node.arguments.nil? && node.block.nil? && immutable?(node.receiver, frozen: true)
      when Prism::ArrayNode
        frozen && node.elements.all? { |element| immutable?(element) }
      when Prism::HashNode
        return false unless frozen

        node.elements.all? do |entry|
          entry.is_a?(Prism::AssocNode) && immutable?(entry.key) && immutable?(entry.value)
        end
      else
        false
      end
    end
  end
end
