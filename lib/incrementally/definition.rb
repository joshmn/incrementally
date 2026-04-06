# frozen_string_literal: true

module Incrementally
  class Definition
    attr_reader :name, :line, :code, :visibility, :references, :class_methods

    def initialize(node, visibility:, class_methods: nil)
      raise Unsupported if node.receiver && !node.receiver.is_a?(Prism::SelfNode)
      raise Unsupported unless node.body.nil? || node.body.is_a?(Prism::StatementsNode) || node.body.is_a?(Prism::BeginNode)

      @singleton = !node.receiver.nil?
      @class_methods = class_methods
      @name = node.name
      @visibility = @singleton ? :public : visibility
      @line = node.location.start_line
      @code = node.slice
      @references = []
      @class_state_access = node.breadth_first_search do |child|
        if child.is_a?(Prism::ConstantReadNode) || child.is_a?(Prism::ConstantPathNode)
          @references << child.slice.delete_prefix('::')
        end

        class_state_access?(child)
      end
    end

    def key
      [class_methods ? :class_methods : @singleton, name]
    end

    def owner(target)
      @singleton ? target.singleton_class : target
    end

    def ordinary_hook?(target)
      if @singleton
        hook = target.method(:singleton_method_added)

        return true if hook.owner == BasicObject
        return false unless defined?(ActiveRecord::Base) && target.is_a?(Class) && target < ActiveRecord::Base
        return false if Kernel.respond_to?(name)

        hook.owner == ActiveRecord::Scoping::Named::ClassMethods && hook.super_method.owner == BasicObject
      else
        hook = target.method(:method_added)

        return true if hook.owner == Module
        return false unless defined?(AbstractController::Base) && target.is_a?(Class) && target < AbstractController::Base

        hook.owner == AbstractController::Base.singleton_class && hook.super_method.owner == Module
      end
    end

    def same_as?(other)
      other && code == other.code && line == other.line && class_methods == other.class_methods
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

      node.type.start_with?('class_variable_') || ((@singleton || class_methods) && node.type.start_with?('instance_variable_'))
    end
  end
end
