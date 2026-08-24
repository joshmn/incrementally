# frozen_string_literal: true

module Incrementally
  module Patchables
    class SingletonClass < Declaration
      def self.handles?(target, node)
        node.is_a?(Prism::SingletonClassNode)
      end

      def record(node, &block)
        unless node.expression.is_a?(Prism::SelfNode) && node.body.is_a?(Prism::StatementsNode)
          raise Unsupported, 'Expected class << self with ordinary methods'
        end

        each_method(node.body, :singleton_class, &block)
        [:singleton_class, node.type]
      end
    end
  end
end
