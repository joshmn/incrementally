# frozen_string_literal: true

module Incrementally

  class Source
    attr_reader :names, :definitions, :structure, :headers, :directive

    def initialize(text)
      source = text.dup.force_encoding(Encoding::UTF_8)
      raise Unsupported unless source.valid_encoding?
      tree = Prism.parse(source)
      raise Unsupported unless tree.success? && !tree.data_loc
      raise Unsupported if Prism.lex(source).value.any? { |token, _| token.type == :HEREDOC_START }

      raise Unsupported unless tree.magic_comments.all? { |item| item.key == "frozen_string_literal" }
      @directive = tree.magic_comments.first && tree.magic_comments.first.value
      @names = []
      @headers = []
      @definitions = {}
      parse_scope(tree.value.statements)
      @structure = shape(source.b)
    end

    def changes_from(previous)
      raise Unsupported unless structure == previous.structure && definitions.keys == previous.definitions.keys
      definitions.filter_map do |key, definition|
        old = previous.definitions.fetch(key)
        definition unless definition.same_as?(old)
      end
    end

    private

    def parse_scope(statements)
      raise Unsupported unless statements.body.one?
      node = statements.body.first
      raise Unsupported unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
      raise Unsupported unless node.constant_path.is_a?(Prism::ConstantReadNode)
      raise Unsupported unless node.body.is_a?(Prism::StatementsNode)
      @names << node.constant_path.name
      @headers << "#{node.is_a?(Prism::ClassNode) ? "class" : "module"} #{names.last}"

      nested = node.body.body.first
      return parse_scope(node.body) if nested.is_a?(Prism::ModuleNode) || nested.is_a?(Prism::ClassNode)

      node.body.body.each { |item| parse_member(item) }
    end

    def parse_member(item)
      case item
      when Prism::DefNode
        definition = Definition.new(item)
        raise Unsupported if definitions.key?(definition.key)
        definitions[definition.key] = definition
      when Prism::CallNode
        raise Unsupported if item.receiver || item.block
        return if %i[private protected public].include?(item.name) && !item.arguments
        raise Unsupported unless %i[attr_reader attr_writer attr_accessor].include?(item.name)
        raise Unsupported unless item.arguments && item.arguments.arguments.all?(Prism::SymbolNode)
      when Prism::ConstantWriteNode
        raise Unsupported unless [Prism::IntegerNode, Prism::StringNode, Prism::SymbolNode].include?(item.value.class)
      else
        raise Unsupported
      end
    end

    def shape(bytes)
      offset = 0
      fragments = definitions.values.map do |definition|
        body = definition.body
        fragment = bytes.byteslice(offset...body.start_offset)
        offset = body.end_offset
        fragment
      end
      fragments << bytes.byteslice(offset..)
    end
  end
end
