# frozen_string_literal: true

module Incrementally

  class Definition
    attr_reader :name, :body, :line, :code

    def initialize(node)
      raise Unsupported if node.receiver && !node.receiver.is_a?(Prism::SelfNode)
      raise Unsupported unless node.body.is_a?(Prism::StatementsNode)
      @singleton = !node.receiver.nil?
      @name = node.name
      @body = node.body.location
      @line = node.location.start_line
      @code = node.slice
    end

    def key
      [@singleton, name]
    end

    def owner(target)
      @singleton ? target.singleton_class : target
    end

    def ordinary_hook?(target)
      if @singleton
        target.method(:singleton_method_added).owner == BasicObject
      else
        target.method(:method_added).owner == Module
      end
    end

    def same_as?(other)
      code == other.code && line == other.line
    end
  end
end
