# frozen_string_literal: true

module Incrementally
  module Patchables
    class Mixin < Declaration
      def self.handles?(target, node)
        node.is_a?(Prism::CallNode) && node.name == :include
      end

      def record(call)
        unless @loaded && @target.is_a?(Class) && @target.method(:include).owner == Module &&
            (call in Prism::CallNode[block: nil, arguments: Prism::ArgumentsNode[arguments: [Prism::ConstantReadNode | Prism::ConstantPathNode]]])
          raise Unsupported
        end

        name = call.arguments.arguments.first.full_name.delete_prefix('::')
        matches = @target.ancestors.select do |mod|
          mod.instance_of?(Module) && (mod.name == name || mod.name&.end_with?("::#{name}"))
        end
        raise Unsupported, "Cannot verify the module included by #{name}" unless matches.one?

        mod = matches.first
        file = @loaded.each_value.find { |entry| entry.target.equal?(mod) }
        raise Unsupported, "No loaded source for #{name}" unless file

        verify!(mod, file)
        [call.name, call.slice]
      rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
        raise Unsupported, 'The included module name is dynamic'
      end

      private

      def verify!(mod, file)
        source = Source.new(file.source, target: mod)
        ordinary = source.structure.entries.all? do |kind, name, *|
          kind == :scope || kind == :call && name == :extend
        end
        hooks = ActiveSupport::Concern === mod ? ActiveSupport::Concern : Module
        unless ordinary && source.names.join('::') == mod.name && source.definitions.keys.none?(&:first) &&
            mod.method(:included).owner == hooks && mod.method(:append_features).owner == hooks &&
            !mod.instance_variable_defined?(:@_included_block)
          raise Unsupported, "#{mod.name} may run setup when included"
        end
      end
    end
  end
end
