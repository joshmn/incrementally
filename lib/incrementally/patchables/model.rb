# frozen_string_literal: true

module Incrementally
  module Patchables
    class Model < Declaration
      ASSOCIATIONS = %i[belongs_to has_many has_one has_and_belongs_to_many].freeze

      TRANSACTIONS = %i[
        before_commit after_commit after_rollback after_create_commit
        after_update_commit after_save_commit after_destroy_commit
      ].freeze

      CACHED_SETTINGS = %i[table_name table_name_prefix table_name_suffix inheritance_column model_name].freeze

      def self.ordinary_hook?(target, hook, name)
        return false unless hook.name == :singleton_method_added
        return false unless defined?(ActiveRecord::Base) && target.is_a?(Class) && target < ActiveRecord::Base
        return false if Kernel.respond_to?(name)

        hook.owner == ActiveRecord::Scoping::Named::ClassMethods && hook.super_method.owner == BasicObject
      end

      def self.check_overrides!(target, definitions)
        definitions.each do |(kind, name), definition|
          next unless CACHED_SETTINGS.include?(name)
          next unless target.instance_of?(Module) || kind && model_setting?(target, name)

          raise Unsupported.new("Rails can cache the result of #{name}", line: definition.line)
        end
      end

      def self.model_setting?(target, name)
        return true if %i[table_name_prefix table_name_suffix].include?(name)
        return false unless target.is_a?(Class)

        defined?(ActiveModel::Conversion) && target < ActiveModel::Conversion
      end

      def self.check_addition!(owner, name, visibility)
        return unless name == :default_scope
        return unless owner.instance_of?(Module) || defined?(ActiveRecord::Base) && owner < ActiveRecord::Base.singleton_class

        raise Unsupported, 'Active Record caches whether a model overrides default_scope'
      end

      def self.declaration_owner(target, name)
        return unless defined?(ActiveRecord::Base) && target < ActiveRecord::Base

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

      def record(call)
        raise Unsupported if call.name == :default_scope && !call.block

        super
      end

      private

      def deferred_block?(call)
        return false unless call.block.is_a?(Prism::BlockNode)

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

      def record_arguments(name, arguments)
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
    end
  end
end
