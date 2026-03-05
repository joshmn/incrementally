# frozen_string_literal: true

module Incrementally
  class ControllerDeclarations
    CALLBACKS = %i[
      before_action after_action around_action
      append_before_action append_after_action append_around_action
      prepend_before_action prepend_after_action prepend_around_action
      skip_before_action skip_after_action skip_around_action
    ].freeze

    def initialize(target)
      raise Unsupported unless defined?(ActionController::Metal) && target.is_a?(Class) && target < ActionController::Metal

      @target = target
      @names = []
    end

    def record(call)
      raise Unsupported unless call.arguments && rails_declaration?(call.name)

      arguments = call.arguments.arguments.dup
      options = arguments.pop if arguments.last.is_a?(Prism::KeywordHashNode)
      layout = call.name == :layout
      raise Unsupported if options && !options.elements.all? { |option| supported_option?(option, layout: layout) }

      if layout
        raise Unsupported unless arguments.one? && layout_name?(arguments.first)
      else
        raise Unsupported if arguments.empty? || !arguments.all?(Prism::SymbolNode)
      end

      @names << call.name
    end

    def check_conflicts!(definitions)
      raise Unsupported if @names.any? { |name| definitions.key?([true, name]) }
      raise Unsupported if @names.include?(:layout) && definitions.key?([false, :_layout])
    end

    private

    def rails_declaration?(name)
      return false unless name == :layout || CALLBACKS.include?(name)
      return false unless @target.respond_to?(name)

      owner = @target.method(name).owner
      return owner == AbstractController::Callbacks::ClassMethods unless name == :layout

      defined?(ActionView::Layouts::ClassMethods) && owner == ActionView::Layouts::ClassMethods
    end

    def layout_name?(node)
      node.is_a?(Prism::FalseNode) || node.is_a?(Prism::NilNode) || literal_name?(node)
    end

    def literal_name?(node)
      node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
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
