# frozen_string_literal: true

module Incrementally
  module Patchables
    class Controller < Declaration
      ACTION_CALLBACKS = %i[
        before_action after_action around_action
        append_before_action append_after_action append_around_action
        prepend_before_action prepend_after_action prepend_around_action
        skip_before_action skip_after_action skip_around_action
      ].freeze

      def self.declaration_owner(target, name)
        return unless defined?(ActionController::Metal) && target < ActionController::Metal
        return AbstractController::Callbacks::ClassMethods if ACTION_CALLBACKS.include?(name)
        return ActionView::Layouts::ClassMethods if name == :layout && defined?(ActionView::Layouts::ClassMethods)
      end

      def self.ordinary_hook?(target, hook, name)
        return false unless hook.name == :method_added
        return false unless defined?(AbstractController::Base) && target.is_a?(Class) && target < AbstractController::Base

        hook.owner == AbstractController::Base.singleton_class && hook.super_method.owner == Module
      end

      def self.refresh(owner)
        return unless defined?(AbstractController::Base)

        if owner.instance_of?(Module)
          AbstractController::Base.descendants.each do |controller|
            controller.clear_action_methods! if controller < owner
          end
        elsif owner < AbstractController::Base
          owner.descendants.each(&:clear_action_methods!)
        end
      end

      private

      def record_arguments(name, arguments)
        options = arguments.pop if arguments.last.is_a?(Prism::KeywordHashNode)
        layout = name == :layout
        if options && !options.elements.all? { |option| supported_option?(option, layout: layout) }
          raise Unsupported, "Unsupported options on #{name}"
        end

        if layout
          raise Unsupported, 'The layout is computed at class load time' unless arguments.one? && layout_name?(arguments.first)
        else
          unless arguments.any? && arguments.all?(Prism::SymbolNode)
            raise Unsupported, "#{name} needs literal callback names to patch safely"
          end
        end

        @reserved << [false, :_layout] if layout
      end

      def layout_name?(node)
        node.is_a?(Prism::FalseNode) || node.is_a?(Prism::NilNode) || literal_name?(node)
      end

      def supported_option?(option, layout:)
        return false unless option.is_a?(Prism::AssocNode) && option.key.is_a?(Prism::SymbolNode)

        value = option.value
        values = value.is_a?(Prism::ArrayNode) ? value.elements : [value]

        case option.key.unescaped
        when 'only', 'except'
          values.all? { |item| literal_name?(item) }
        when 'if', 'unless'
          !layout && values.all?(Prism::SymbolNode)
        when 'raise'
          !layout && (value.is_a?(Prism::TrueNode) || value.is_a?(Prism::FalseNode))
        else
          false
        end
      end
    end
  end
end
