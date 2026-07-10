# frozen_string_literal: true

module Incrementally
  module Patchables
    class Concern < Declaration
      HOOKS = %i[included prepended append_features prepend_features class_methods extended extend_object].freeze

      def self.handles?(target, node)
        target.instance_of?(Module) && (node.is_a?(Prism::ModuleNode) || %i[extend class_methods].include?(node.name))
      end

      def record(node, &block)
        if node.is_a?(Prism::CallNode) && node.name == :extend
          raise Unsupported, 'Multiple extensions can change method lookup' if @extended

          check_extension!(node)
          @extended = true
          return [node.name, node.slice]
        end

        raise Unsupported, 'Expected a concern with class methods' unless @extended

        each_method(node, &block)
        [:class_methods, node.type]
      end

      def check!(definitions)
        if HOOKS.any? { |name| definitions.key?([true, name]) }
          raise Unsupported, 'The concern defines its own inclusion hook'
        end

        definitions.each_value do |definition|
          next unless definition.class_methods

          definition.host_calls.each do |name, line|
            next if definitions.key?([:class_methods, name])

            raise Unsupported.new("#{name} could run setup on the class that uses this concern", line: line)
          end
        end
      end

      private

      def check_extension!(extension)
        arguments = extension.arguments&.arguments
        unless extension.block.nil? && (arguments in [Prism::ConstantPathNode => path])
          raise Unsupported, 'Expected a single concern extension'
        end
        unless %w[ActiveSupport::Concern ::ActiveSupport::Concern].include?(path.full_name)
          raise Unsupported, 'extend can change method lookup or retain an old method'
        end
        unless ActiveSupport::Concern === @target && @target.method(:extend).owner == Kernel
          raise Unsupported, 'Expected a loaded ActiveSupport::Concern'
        end
      rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
        raise Unsupported, 'The extended module name is dynamic'
      end

      def each_method(node)
        kind, statements = class_methods_body(node)
        check_owner!
        visibility = :public

        statements.body.each do |item|
          case item
          in Prism::DefNode[receiver: nil]
            yield item, visibility, kind
          in Prism::CallNode[receiver: nil, arguments: nil, block: nil, name: :private | :protected | :public]
            visibility = item.name
          else
            raise Unsupported.new('Expected an ordinary method in ClassMethods', line: item.location.start_line)
          end
        end
      end

      def class_methods_body(node)
        case node
        in Prism::CallNode[receiver: nil, name: :class_methods, arguments: nil,
                           block: Prism::BlockNode[parameters: nil, body: Prism::StatementsNode => body]]
          raise Unsupported, 'Rails no longer owns class_methods' unless @target.method(:class_methods).owner == ActiveSupport::Concern

          [:block, body]
        in Prism::ModuleNode[constant_path: Prism::ConstantReadNode[name: :ClassMethods], body: Prism::StatementsNode => body]
          [:module, body]
        else
          raise Unsupported, 'Expected a literal class_methods block or module ClassMethods'
        end
      end

      def check_owner!
        unless @target.const_defined?(:ClassMethods, false) && !@target.autoload?(:ClassMethods, false)
          raise Unsupported, 'ClassMethods has not been loaded on this concern'
        end

        owner = @target.const_get(:ClassMethods, false)
        unless owner.instance_of?(Module) && owner.method(:module_eval).owner == Module
          raise Unsupported, 'Expected an ordinary ClassMethods module'
        end
      end
    end
  end
end
