# frozen_string_literal: true

module Incrementally
  class RailsDeclarations
    ACTION_CALLBACKS = %i[
      before_action after_action around_action
      append_before_action append_after_action append_around_action
      prepend_before_action prepend_after_action prepend_around_action
      skip_before_action skip_after_action skip_around_action
    ].freeze

    ASSOCIATIONS = %i[belongs_to has_many has_one has_and_belongs_to_many].freeze

    TRANSACTIONS = %i[
      before_commit after_commit after_rollback after_create_commit
      after_update_commit after_save_commit after_destroy_commit
    ].freeze

    def initialize(target, constants)
      raise Unsupported unless target.is_a?(Module)

      @target = target
      @constants = constants
      @controller = defined?(ActionController::Metal) && target < ActionController::Metal
      @model = defined?(ActiveRecord::Base) && target < ActiveRecord::Base
      @reserved = []
    end

    def record(call)
      owner = declaration_owner(call.name)
      raise Unsupported unless owner && @target.respond_to?(call.name, call.name == :default_scope)
      raise Unsupported, "Rails no longer owns #{call.name}" unless @target.method(call.name).owner == owner

      if call.block
        raise Unsupported, "#{call.name} has an unsupported block" unless deferred_block?(call)

        check_body!(call.block)
      elsif !call.arguments || call.name == :default_scope
        raise Unsupported
      end

      @reserved << [true, call.name]
      arguments = call.arguments ? call.arguments.arguments.dup : []
      if call.name == :delegate
        record_delegate(arguments)
      elsif @controller
        record_controller(call.name, arguments)
      else
        record_model(call.name, arguments)
      end
    end

    def check_conflicts!(definitions)
      conflict = @reserved.find { |key| definitions.key?(key) }
      raise Unsupported, "A Rails declaration and a method both use #{conflict.last}" if conflict
    end

    private

    def declaration_owner(name)
      return Module if name == :delegate

      if @controller
        return AbstractController::Callbacks::ClassMethods if ACTION_CALLBACKS.include?(name)
        return ActionView::Layouts::ClassMethods if name == :layout && defined?(ActionView::Layouts::ClassMethods)
      end

      return unless @model

      case name
      when *ASSOCIATIONS
        ActiveRecord::Associations::ClassMethods
      when :validates_presence_of, :validates_uniqueness_of, :validates_absence_of, :validates_length_of,
           :validates_size_of, :validates_associated, :validates_numericality_of
        ActiveRecord::Validations::ClassMethods
      when :validate, :validates
        ActiveModel::Validations::ClassMethods
      when :before_validation, :after_validation
        ActiveModel::Validations::Callbacks::ClassMethods
      when *TRANSACTIONS
        ActiveRecord::Transactions::ClassMethods
      when *ActiveRecord::Callbacks::CALLBACKS
        ActiveRecord::Base.singleton_class
      when :enum
        ActiveRecord::Enum
      when :scope
        ActiveRecord::Scoping::Named::ClassMethods
      when :default_scope
        ActiveRecord::Scoping::Default::ClassMethods
      when :accepts_nested_attributes_for
        ActiveRecord::NestedAttributes::ClassMethods
      end
    end

    def deferred_block?(call)
      return false unless @model && call.block.is_a?(Prism::BlockNode)

      call.name == :default_scope || call.name == :validate ||
        ActiveRecord::Callbacks::CALLBACKS.include?(call.name) || TRANSACTIONS.include?(call.name)
    end

    def check_body!(body)
      unsafe = body.breadth_first_search do |node|
        next true if node.is_a?(Prism::SourceLineNode) || node.type.start_with?('class_variable_')
        next false unless node.is_a?(Prism::CallNode)

        node.name.start_with?('class_variable_', 'instance_variable_') ||
          %i[method public_method instance_method public_instance_method].include?(node.name)
      end
      raise Unsupported.new('The block may retain old code or state', line: unsafe.location.start_line) if unsafe
    end

    def record_model(name, arguments)
      if name == :scope
        unless arguments.size == 2 && literal_name?(arguments.first) && arguments.last.is_a?(Prism::LambdaNode)
          raise Unsupported, 'Expected a scope name and a lambda'
        end

        check_body!(arguments.last)
        @reserved << [true, arguments.first.unescaped.to_sym]
        return
      end

      if ASSOCIATIONS.include?(name) && arguments[1].is_a?(Prism::LambdaNode)
        check_body!(arguments.delete_at(1))
      end

      raise Unsupported, "#{name} needs literal arguments" unless arguments.all? { |argument| literal?(argument) }
    end

    def record_delegate(arguments)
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

    def literal?(node)
      case node
      when Prism::ConstantReadNode
        @constants.include?(node.name)
      when Prism::RangeNode
        node.left.is_a?(Prism::IntegerNode) && node.right.is_a?(Prism::IntegerNode)
      when Prism::ArrayNode
        node.elements.all? { |element| literal?(element) }
      when Prism::HashNode, Prism::KeywordHashNode
        node.elements.all? { |entry| entry.is_a?(Prism::AssocNode) && literal?(entry.key) && literal?(entry.value) }
      when Prism::SymbolNode, Prism::StringNode, Prism::IntegerNode, Prism::FloatNode,
           Prism::TrueNode, Prism::FalseNode, Prism::NilNode, Prism::RegularExpressionNode
        true
      else
        false
      end
    end

    def record_controller(name, arguments)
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
