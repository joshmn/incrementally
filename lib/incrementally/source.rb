# frozen_string_literal: true

module Incrementally
  class Source
    attr_reader :names, :definitions, :structure, :headers, :directive

    def initialize(file, target: nil, loaded: nil)
      file = ParsedFile.new(file) unless file.is_a?(ParsedFile)
      @directive = file.directive
      @heredocs = file.heredocs
      @target = target
      @loaded = loaded
      @names = []
      @headers = []
      @definitions = {}
      @accessors = []
      @constants = []
      @structure = Structure.new
      @visibility = :public

      parse_scope(file.statements)
      @heredocs.each { |location| structure.record_text(:heredoc, location) }
      @declarations.check!(definitions) if @declarations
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

      edited = changes.reject { |definition| definition.moved_from?(previous.definitions[definition.key]) }
      check_class_state!(edited)
      previous.check_class_state!(previous.definitions.values_at(*edited.map(&:key)).compact, previous: true)
      Patchables.check_overrides!(@target, edited.to_h { |definition| [definition.key, definition] })

      changes
    end

    def class_state?
      definitions.each_value.any?(&:class_state?)
    end

    def callers_of(name)
      @callers ||= definitions.each_value.each_with_object({}) do |definition, callers|
        definition.host_calls&.each_key { |callee| (callers[callee] ||= []) << definition.name }
      end

      names = [name]
      names.each do |callee|
        @callers[callee]&.each { |caller| names << caller unless names.include?(caller) }
      end
      names
    end

    protected

    def check_class_state!(methods, previous: false)
      method = methods.find(&:class_state?)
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
      if (nested.is_a?(Prism::ModuleNode) || nested.is_a?(Prism::ClassNode)) && !complete?(node.body)
        return parse_scope(node.body)
      end

      node.body.body.each { |item| parse_member(item) }
    end

    def complete?(body)
      return @target.name == names.join('::') if @target

      !body.body.one?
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
      when Prism::ModuleNode, Prism::SingletonClassNode
        settle(item) { parse_declaration(item) }
      when Prism::CallNode
        parse_call(item)
      when Prism::ConstantWriteNode
        @constants << item.name if immutable?(item.value)
        structure.record(item, :constant, item.name, item.slice)
      else
        settle(item)
      end
    rescue Unsupported => error
      raise error.at(line: item.location.start_line, detail: 'Unsupported method definition')
    end

    def record_method(item, visibility:, context: nil)
      definition = Definition.new(item, visibility: visibility, context: context)
      raise Unsupported, "#{item.name} is defined more than once" if definitions.key?(definition.key)

      definitions[definition.key] = definition
      @heredocs.reject! do |location|
        item.location.start_offset <= location.start_offset && location.end_offset <= item.location.end_offset
      end
    end

    def parse_declaration(item)
      @declarations ||= Patchables::Declarations.new(@target, @constants, loaded: @loaded)
      name, signature = @declarations.record(item) do |node, visibility, kind|
        record_method(node, visibility: visibility, context: kind)
      end
      structure.record(item, :call, name, @visibility, signature)
    end

    def parse_call(item)
      if item.name == :module_function
        raise Unsupported.new('module_function keeps a copy of each method', line: item.location.start_line)
      end

      if !item.receiver && !item.block && %i[private protected public].include?(item.name)
        unless item.arguments
          @visibility = item.name
          return
        end

        if (item.arguments.arguments in [Prism::DefNode[receiver: nil] => method])
          return record_method(method, visibility: item.name)
        end
      end

      if !item.receiver && %i[attr_reader attr_writer attr_accessor].include?(item.name)
        parse_accessors(item)
      elsif item.receiver
        settle(item)
      else
        settle(item) { parse_declaration(item) }
      end
    end

    def parse_accessors(item)
      arguments = item.arguments&.arguments || []

      arguments.grep(Prism::SymbolNode).each do |argument|
        name = argument.unescaped
        @accessors << name.to_sym unless item.name == :attr_writer
        @accessors << "#{name}=".to_sym unless item.name == :attr_reader
      end

      structure.record(item, :call, item.name, @visibility, item.slice)
    end

    def settle(item)
      recorded = definitions.dup
      yield if block_given?
      return if block_given?

      structure.record(item, :call, label(item), @visibility, item.slice)
    rescue Unsupported
      @definitions = recorded
      structure.record(item, :call, label(item), @visibility, item.slice)
    end

    def label(item)
      item.respond_to?(:name) ? item.name : item.type.to_s.delete_suffix('_node').tr('_', ' ')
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
