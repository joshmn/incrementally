# frozen_string_literal: true

module Incrementally
  module Patchables
    class Delegation < Declaration
      def self.declaration_owner(target, name)
        Module if name == :delegate
      end

      private

      def record_arguments(name, arguments)
        raise Unsupported unless arguments.all? { |argument| literal?(argument) }

        options = arguments.pop
        raise Unsupported unless options.is_a?(Prism::KeywordHashNode) && arguments.all? { |argument| literal_name?(argument) }
        raise Unsupported unless options.elements.all? { |option| option.key.is_a?(Prism::SymbolNode) }

        options = options.elements.to_h { |option| [option.key.unescaped, option.value] }
        target = options['to']
        raise Unsupported unless literal_name?(target)

        prefix = options['prefix']
        prefix = target if prefix.is_a?(Prism::TrueNode)
        raise Unsupported if prefix && !literal_name?(prefix)

        arguments.each do |argument|
          method = argument.unescaped
          @reserved << [false, prefix ? :"#{prefix.unescaped}_#{method}" : method.to_sym]
          @reserved << [true, method.to_sym] if target.unescaped == 'class'
        end
      end
    end
  end
end
