# frozen_string_literal: true

module Incrementally
  class Captures < Prism::Visitor
    Reference = Struct.new(:receiver, :line, :holder, :any_host)
    Analysis = Struct.new(:source, :references, :symbols, :macros)

    SETTERS = Patchables::Model::CACHED_SETTINGS.map { |name| :"#{name}=" }.freeze
    REFERENCES = %i[method public_method instance_method public_instance_method].freeze
    STORES = %i[[]= << push append unshift prepend add store concat merge! update replace fetch compute_if_absent].freeze
    LOOKUP = /\b(?:public_)?(?:instance_)?method[ (]+[a-z_]/
    CALLBACKS = [*Patchables::Controller::ACTION_CALLBACKS, *Patchables::Model::TRANSACTIONS, :rescue_from, :validate,
                 :before_validation, :after_validation, :before_save, :around_save, :after_save,
                 :before_create, :around_create, :after_create, :before_update, :around_update, :after_update,
                 :before_destroy, :around_destroy, :after_destroy].freeze
    INCLUSION = %i[included prepended].freeze
    IMMEDIATE = [*INCLUSION, :with_options, :class_eval, :class_exec, :module_eval, :module_exec, :instance_eval, :tap, :each].freeze

    def initialize
      @analyses = {}
      @usages = {}
      clear
    end

    def clear
      @targets = {}
      @files = {}
      @checked = {}
      @lifetime = Lifetime.new(@usages)
    end

    def record(path, file)
      @lifetime.record(path, file)
      @targets[path] = file.target
      @files[path] = file
      @checked.clear
    end

    def check!(patch, source)
      checked = @checked[patch.owner] ||= {}
      names = source.callers_of(patch.name).reject { |name| checked[name] }
      return if names.empty?

      receivers = @targets.each_value.filter_map do |target|
        Lifetime.short_name(target) if patch.applies_to?(target)
      end
      check_macros!(patch)
      constants = receivers.map(&:b)
      tokens = names.map { |name| name.name.b }

      @files.each do |path, file|
        next unless tokens.any? { |token| file.source.include?(token) }

        host = patch.applies_to?(file.target) || patch.mixes_in?(file.target)
        inclusion = file.source.include?('included') || file.source.include?('prepended')
        next unless host || inclusion || constants.any? { |name| file.source.include?(name) }

        references = analysis(path).references
        names.each do |name|
          reference = references[name]&.find { |found| kept?(found, receivers, host, file.target) }
          next unless reference

          raise Unsupported.new("This file may have kept #{patch.label} or its result", path: path, line: reference.line)
        end
      end

      names.each { |name| checked[name] = true }
    end

    def visit_class_node(node)
      name = node.constant_path.name.to_s if node.constant_path.respond_to?(:name)
      within(scope: name, holder: nil, running: true) { super }
    end

    alias visit_module_node visit_class_node

    def visit_singleton_class_node(node)
      within(scope: nil, holder: nil, running: true) { super }
    end

    def visit_def_node(node)
      class_level = !node.receiver.nil? || @scope.nil?
      if Patchables::Model::CACHED_SETTINGS.include?(node.name) || class_level && class_state?(node)
        capture(node.body)
      end

      method = @method
      @method = node.name
      within(scope: @scope, holder: (@scope unless class_level), running: false) { super }
      @method = method
    end

    def visit_lambda_node(node)
      within(scope: @scope, holder: @holder, running: false) { super }
    end

    def visit_call_node(node)
      if @running
        remember(node.name, node.receiver, node, any_host: @inclusion)
        node.arguments&.arguments&.grep(Prism::SymbolNode)&.each do |argument|
          (@passed[argument.unescaped.to_sym] ||= {})[node.name] ||= node.location.start_line
        end
      end
      record_reference(node)
      return super unless @running && node.block.is_a?(Prism::BlockNode)

      visit(node.receiver)
      visit(node.arguments)
      inclusion = @inclusion
      @inclusion ||= INCLUSION.include?(node.name)
      holder = @scope if CALLBACKS.include?(node.name)
      within(scope: nil, holder: holder, running: IMMEDIATE.include?(node.name)) { visit(node.block) }
      @inclusion = inclusion
    end

    def visit_alias_method_node(node)
      remember(node.old_name.unescaped.to_sym, nil, node) if node.old_name.is_a?(Prism::SymbolNode)
    end

    def visit_index_or_write_node(node)
      capture(node.value) if shared?(node.receiver)
      super
    end

    def visit_instance_variable_write_node(node)
      capture(node.value, holder: @holder)
      super
    end

    alias visit_instance_variable_or_write_node visit_instance_variable_write_node

    def visit_constant_write_node(node)
      capture(node.value)
      super
    end

    alias visit_constant_path_write_node visit_constant_write_node
    alias visit_constant_or_write_node visit_constant_write_node
    alias visit_constant_path_or_write_node visit_constant_write_node
    alias visit_constant_and_write_node visit_constant_write_node
    alias visit_constant_path_and_write_node visit_constant_write_node
    alias visit_class_variable_write_node visit_constant_write_node
    alias visit_class_variable_or_write_node visit_constant_write_node
    alias visit_global_variable_write_node visit_constant_write_node
    alias visit_global_variable_or_write_node visit_constant_write_node

    private

    def analysis(path)
      source = @files.fetch(path).source
      known = @analyses[path]
      return known if known && known.source == source

      @found = {}
      @passed = {}
      @macros = []
      @scope = @holder = @inclusion = @method = nil
      @running = true
      visit(Prism.parse(source).value)
      @analyses[path] = Analysis.new(source, @found, @passed, @macros)
    end

    def check_macros!(patch)
      macros = @files.flat_map do |path, file|
        file.source.match?(LOOKUP) ? analysis(path).macros : []
      end
      return if macros.empty?

      token = patch.name.name.b
      @files.each do |path, file|
        next unless file.source.include?(token) && (patch.applies_to?(file.target) || patch.mixes_in?(file.target))

        line = analysis(path).symbols[patch.name]&.find { |macro, _| macros.include?(macro) }&.last
        raise Unsupported.new("A class method may have kept #{patch.label}", path: path, line: line) if line
      end
    end

    def within(scope:, holder:, running:)
      previous = [@scope, @holder, @running]
      @scope = scope
      @holder = holder
      @running = running
      yield
    ensure
      @scope, @holder, @running = previous
    end

    def kept?(reference, receivers, host, target)
      return false unless reference.receiver ? receivers.include?(reference.receiver) : host || reference.any_host

      !(reference.holder && reference.holder == Lifetime.short_name(target) && @lifetime.short?(target))
    end

    def record_reference(node)
      if SETTERS.include?(node.name)
        capture(node.arguments)
      elsif STORES.include?(node.name) && shared?(node.receiver)
        capture(node.arguments)
        capture(node.block)
      elsif node.name == :alias_method || REFERENCES.include?(node.name)
        argument = node.arguments&.arguments&.fetch(node.name == :alias_method ? 1 : 0, nil)
        if argument.is_a?(Prism::SymbolNode) || argument.is_a?(Prism::StringNode)
          remember(argument.unescaped.to_sym, node.receiver, node)
        elsif argument && @method
          @macros << @method
        end
      end
    end

    def capture(expression, holder: nil)
      pending = [expression].compact
      until pending.empty?
        node = pending.shift
        next if node.is_a?(Prism::LambdaNode) || node.is_a?(Prism::DefNode)

        if node.is_a?(Prism::CallNode)
          remember(node.name, node.receiver, node, holder: holder)
          argument = node.arguments&.arguments&.first
          if %i[send public_send].include?(node.name) && argument.is_a?(Prism::SymbolNode)
            remember(argument.unescaped.to_sym, node.receiver, node, holder: holder)
          end
        end
        pending.concat(node.compact_child_nodes)
      end
    end

    def remember(name, receiver, node, holder: nil, any_host: false)
      receiver = receiver.receiver if receiver.is_a?(Prism::CallNode) && receiver.name == :new
      constant = receiver.name.to_s if receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)
      (@found[name] ||= []) << Reference.new(constant, node.location.start_line, holder, any_host)
    end

    def shared?(node)
      return true if node.is_a?(Prism::GlobalVariableReadNode) || node.is_a?(Prism::ClassVariableReadNode)
      return @holder.nil? if node.is_a?(Prism::InstanceVariableReadNode)

      (node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)) && node.name.match?(/\A[A-Z0-9_]+\z/)
    end

    def class_state?(node)
      !node.breadth_first_search { |child| child.type.start_with?('instance_variable_', 'class_variable_') }.nil?
    end
  end
end
