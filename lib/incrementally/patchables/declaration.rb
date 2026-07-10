# frozen_string_literal: true

module Incrementally
  module Patchables
    class Declaration
      def self.handles?(target, node)
        node.is_a?(Prism::CallNode) && !!declaration_owner(target, node.name)
      end

      def initialize(target, constants)
        @target = target
        @constants = constants
        @reserved = []
      end

      def record(call)
        owner = self.class.declaration_owner(@target, call.name)
        raise Unsupported unless owner && @target.respond_to?(call.name, true)
        raise Unsupported, "Rails no longer owns #{call.name}" unless @target.method(call.name).owner == owner

        if call.block
          raise Unsupported, "#{call.name} has an unsupported block" unless deferred_block?(call)

          check_body!(call.block)
        elsif !call.arguments
          raise Unsupported
        end

        @reserved << [true, call.name]
        record_arguments(call.name, call.arguments ? call.arguments.arguments.dup : [])
        [call.name, call.slice]
      end

      def check!(definitions)
        conflict = @reserved.find { |key| definitions.key?(key) }
        raise Unsupported, "A Rails declaration and a method both use #{conflict.last}" if conflict
      end

      private

      def deferred_block?(call)
        false
      end

      def literal?(node)
        case node
        when Prism::ConstantReadNode
          @constants.include?(node.name)
        when Prism::RangeNode
          node.left.is_a?(Prism::IntegerNode) && node.right.is_a?(Prism::IntegerNode)
        when Prism::ArrayNode
          node.elements.all? { |element| literal?(element) }
        when Prism::HashNode, Prism::KeywordHashNode
          node.elements.all? { |entry| entry.is_a?(Prism::AssocNode) && literal?(entry.key) && literal?(entry.value) }
        when Prism::SymbolNode, Prism::StringNode, Prism::IntegerNode, Prism::FloatNode,
             Prism::TrueNode, Prism::FalseNode, Prism::NilNode, Prism::RegularExpressionNode
          true
        else
          false
        end
      end

      def literal_name?(node)
        node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
      end
    end
  end
end
