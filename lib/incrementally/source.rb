# frozen_string_literal: true

module Incrementally
  class Source
    attr_reader :names, :definitions, :structure, :headers, :directive

    def initialize(text, target: nil)
      source = text.dup.force_encoding(Encoding::UTF_8)
      raise Unsupported unless source.valid_encoding?

      tree = Prism.parse(source)
      raise Unsupported unless tree.success? && !tree.data_loc
      raise Unsupported if Prism.lex(source).value.any? { |token, _| token.type == :HEREDOC_START }
      raise Unsupported unless tree.magic_comments.all? { |item| item.key == 'frozen_string_literal' }

      @directive = tree.magic_comments.first&.value
      @target = target
      @names = []
      @headers = []
      @definitions = {}
      @accessors = []
      @structure = [directive]
      @visibility = :public

      parse_scope(tree.value.statements)
      @controller.check_conflicts!(definitions) if @controller
      raise Unsupported if @accessors.any? { |name| definitions.key?([false, name]) }
    end

    def changes_from(previous)
      raise Unsupported unless structure == previous.structure

      previous.definitions.each do |key, original|
        raise Unsupported unless definitions[key]&.visibility == original.visibility
      end

      changes = definitions.filter_map do |key, definition|
        definition unless definition.same_as?(previous.definitions[key])
      end

      raise ClassState if changes.any? && (class_state? || previous.class_state?)

      changes
    end

    def class_state?
      definitions.each_value.any?(&:class_state?)
    end

    private

    def parse_scope(statements)
      raise Unsupported unless statements.body.one?

      node = statements.body.first
      raise Unsupported unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)

      names = constant_names(node.constant_path)
      @names.concat(names)
      @headers << "#{node.is_a?(Prism::ClassNode) ? 'class' : 'module'} #{names.join('::')}"
      superclass = node.superclass if node.is_a?(Prism::ClassNode)
      @structure << [headers.last, superclass&.slice]

      return unless node.body
      raise Unsupported unless node.body.is_a?(Prism::StatementsNode)

      nested = node.body.body.first
      return parse_scope(node.body) if nested.is_a?(Prism::ModuleNode) || nested.is_a?(Prism::ClassNode)

      node.body.body.each { |item| parse_member(item) }
    end

    def constant_names(node)
      return [node.name] if node.is_a?(Prism::ConstantReadNode)
      raise Unsupported unless node.is_a?(Prism::ConstantPathNode) && node.parent

      constant_names(node.parent) + [node.name]
    end

    def parse_member(item)
      case item
      when Prism::DefNode
        definition = Definition.new(item, visibility: @visibility)
        raise Unsupported if definitions.key?(definition.key)

        definitions[definition.key] = definition
      when Prism::CallNode
        parse_call(item)
      when Prism::ConstantWriteNode
        raise Unsupported unless immutable?(item.value)

        @structure << item.slice
      else
        raise Unsupported
      end
    end

    def parse_call(item)
      raise Unsupported if item.receiver || item.block

      if %i[private protected public].include?(item.name) && !item.arguments
        @visibility = item.name
        return
      end

      if %i[attr_reader attr_writer attr_accessor].include?(item.name)
        raise Unsupported unless item.arguments && item.arguments.arguments.all?(Prism::SymbolNode)

        item.arguments.arguments.each do |argument|
          name = argument.unescaped
          @accessors << name.to_sym unless item.name == :attr_writer
          @accessors << "#{name}=".to_sym unless item.name == :attr_reader
        end
      else
        @controller ||= ControllerDeclarations.new(@target)
        @controller.record(item)
      end

      @structure << [@visibility, item.slice]
    end

    def immutable?(node, frozen: false)
      case node
      when Prism::IntegerNode, Prism::SymbolNode
        true
      when Prism::StringNode
        frozen || directive == 'true'
      when Prism::CallNode
        node.name == :freeze && node.arguments.nil? && node.block.nil? && immutable?(node.receiver, frozen: true)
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
