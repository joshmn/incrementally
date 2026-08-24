# frozen_string_literal: true

module Incrementally
  class Captures < Prism::Visitor
    NAME = Module.instance_method(:name)
    CANDIDATE = /alias|method|table_name|inheritance_column|model_name|\|\|=|[@A-Z]\w*+\s*+(?:&&)?=/
    SETTERS = Patchables::Model::CACHED_SETTINGS.map { |name| :"#{name}=" }.freeze
    REFERENCES = %i[method public_method instance_method public_instance_method].freeze

    def initialize
      @targets = {}
      @files = {}
      @references = {}
      @checked = {}
    end

    def record(path, file)
      unless @targets[path].equal?(file.target)
        @targets[path] = file.target
        @checked.clear
      end

      @files.delete(path)
      @references.delete(path)
      return unless file.source.match?(CANDIDATE)

      @checked.clear
      @files[path] = file
    end

    def check!(patch, source)
      return if @files.empty?

      checked = @checked[patch.owner] ||= {}
      names = source.callers_of(patch.name).reject { |name| checked[name] }
      return if names.empty?

      receivers = @targets.each_value.filter_map do |target|
        NAME.bind_call(target)&.split('::')&.last if patch.applies_to?(target)
      end
      constants = receivers.map(&:b)
      tokens = names.map { |name| name.name.b }
      @files.each do |path, file|
        next unless tokens.any? { |token| file.source.include?(token) }

        host = patch.applies_to?(file.target)
        next unless host || constants.any? { |name| file.source.include?(name) }

        references = @references[path] ||= references_in(file.source)
        names.each do |name|
          references[name]&.each do |receiver, line|
            matches = receiver ? receivers.include?(receiver.name) : host
            next unless matches

            raise Unsupported.new("This file may have kept #{patch.label} or its result", path: path, line: line)
          end
        end
      end
      names.each { |name| checked[name] = true }
    end

    def visit_alias_method_node(node)
      remember(node.old_name.unescaped.to_sym, nil, node) if node.old_name.is_a?(Prism::SymbolNode)
    end

    def visit_call_node(node)
      if SETTERS.include?(node.name)
        capture(node.arguments)
      elsif node.name == :alias_method || REFERENCES.include?(node.name)
        argument = node.arguments&.arguments&.fetch(node.name == :alias_method ? 1 : 0, nil)
        if argument.is_a?(Prism::SymbolNode) || argument.is_a?(Prism::StringNode)
          remember(argument.unescaped.to_sym, node.receiver, node)
        end
      end
      super
    end

    def visit_def_node(node)
      capture(node.body) if Patchables::Model::CACHED_SETTINGS.include?(node.name)
      super
    end

    def visit_constant_write_node(node)
      capture(node.value)
      super
    end

    alias visit_constant_path_write_node visit_constant_write_node
    alias visit_constant_or_write_node visit_constant_write_node
    alias visit_constant_path_or_write_node visit_constant_write_node
    alias visit_constant_and_write_node visit_constant_write_node
    alias visit_constant_path_and_write_node visit_constant_write_node
    alias visit_instance_variable_write_node visit_constant_write_node
    alias visit_instance_variable_or_write_node visit_constant_write_node
    alias visit_class_variable_write_node visit_constant_write_node
    alias visit_class_variable_or_write_node visit_constant_write_node

    private

    def references_in(source)
      @found = {}
      visit(Prism.parse(source).value)
      @found
    ensure
      @found = nil
    end

    def capture(expression)
      expression&.breadth_first_search do |node|
        if node.is_a?(Prism::CallNode)
          remember(node.name, node.receiver, node)
          if %i[send public_send].include?(node.name) && (argument = node.arguments&.arguments&.first).is_a?(Prism::SymbolNode)
            remember(argument.unescaped.to_sym, node.receiver, node)
          end
        end
        false
      end
    end

    def remember(name, receiver, node)
      receiver = receiver.receiver if receiver.is_a?(Prism::CallNode) && receiver.name == :new
      constant = receiver.name if receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)
      (@found[name] ||= []) << [constant, node.location.start_line]
    end
  end
end
