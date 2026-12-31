# frozen_string_literal: true

module Incrementally
  class Definition
    attr_reader :name, :line, :code, :visibility, :references, :context, :host_calls

    def initialize(node, visibility:, context: nil)
      raise Unsupported if node.receiver && !node.receiver.is_a?(Prism::SelfNode)
      raise Unsupported unless node.body.nil? || node.body.is_a?(Prism::StatementsNode) || node.body.is_a?(Prism::BeginNode)

      @singleton = !node.receiver.nil? || context == :singleton_class
      @context = context
      @name = node.name
      @parameters = node.parameters
      @visibility = node.receiver ? :public : visibility
      @line = node.location.start_line
      @code = node.slice
      @references = []
      @host_calls = {} if concern_method?
      @class_state_access = node.breadth_first_search do |child|
        if child.is_a?(Prism::ConstantReadNode) || child.is_a?(Prism::ConstantPathNode)
          @references << child.slice.delete_prefix('::')
        elsif child.is_a?(Prism::CallNode) && (!child.receiver || child.receiver.is_a?(Prism::SelfNode))
          @host_calls ||= {}
          @host_calls[child.name] ||= child.location.start_line
        end

        class_state_access?(child)
      end
    end

    def key
      [concern_method? ? :class_methods : @singleton, name]
    end

    def concern_method?
      context == :module || context == :block
    end

    def signature
      @parameters ? @parameters.signature : []
    end

    def owner(target)
      @singleton ? target.singleton_class : target
    end

    def ordinary_hook?(target)
      hook = target.method(@singleton ? :singleton_method_added : :method_added)
      return true if hook.owner == (@singleton ? BasicObject : Module)

      Patchables.ordinary_hook?(target, hook, name)
    end

    def same_as?(other)
      other && code == other.code && line == other.line && context == other.context
    end

    def moved_from?(other)
      !other.nil? && code == other.code && context == other.context && visibility == other.visibility
    end

    def state_line
      @class_state_access.location.start_line
    end

    def class_state?
      !@class_state_access.nil?
    end

    private

    def class_state_access?(node)
      if node.is_a?(Prism::CallNode)
        return node.name.start_with?('instance_variable_', 'class_variable_')
      end

      node.type.start_with?('class_variable_') || ((@singleton || context) && node.type.start_with?('instance_variable_'))
    end
  end
end
