# frozen_string_literal: true

require 'incrementally/patchables/declaration'
require 'incrementally/patchables/singleton_class'
require 'incrementally/patchables/mixin'
require 'incrementally/patchables/concern'
require 'incrementally/patchables/delegation'
require 'incrementally/patchables/controller'
require 'incrementally/patchables/model'
require 'incrementally/patchables/attribute_type'
require 'incrementally/patchables/channel'
require 'incrementally/patchables/subscriber'

module Incrementally
  module Patchables
    RULES = [SingletonClass, Mixin, Concern, Delegation, Controller, Model, AttributeType, Channel, Subscriber].freeze
    DECLARATIONS = RULES.select { |rule| rule.respond_to?(:handles?) }.freeze
    HOOKS = RULES.select { |rule| rule.respond_to?(:ordinary_hook?) }.freeze
    OVERRIDES = RULES.select { |rule| rule.respond_to?(:check_overrides!) }.freeze
    ADDITIONS = RULES.select { |rule| rule.respond_to?(:check_addition!) }.freeze
    CACHES = RULES.select { |rule| rule.respond_to?(:refresh) }.freeze

    def self.ordinary_hook?(target, hook, name)
      HOOKS.any? { |rule| rule.ordinary_hook?(target, hook, name) }
    end

    def self.check_overrides!(target, definitions)
      OVERRIDES.each { |rule| rule.check_overrides!(target, definitions) }
    end

    def self.check_addition!(owner, name, visibility)
      ADDITIONS.each { |rule| rule.check_addition!(owner, name, visibility) }
    end

    def self.refresh(owner)
      CACHES.each { |rule| rule.refresh(owner) }
    end

    class Declarations
      def initialize(target, constants, loaded: nil)
        @target = target
        @constants = constants
        @loaded = loaded
        @handlers = {}
      end

      def record(node, &block)
        raise Unsupported unless @target.is_a?(Module) || node.is_a?(Prism::SingletonClassNode)

        rule = DECLARATIONS.find { |candidate| candidate.handles?(@target, node) }
        raise Unsupported unless rule

        handler = @handlers[rule] ||= rule.new(@target, @constants, loaded: @loaded)
        handler.record(node, &block)
      end

      def check!(definitions)
        @handlers.each_value { |handler| handler.check!(definitions) }
      end
    end
  end
end
