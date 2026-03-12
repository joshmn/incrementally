# frozen_string_literal: true

module Incrementally
  class Patch
    attr_reader :name, :label, :path, :references

    def initialize(target:, path:, source:, definition:, previous:)
      @owner = definition.owner(target)
      @name = definition.name
      @label = "#{target.name}#{@owner.equal?(target) ? '#' : '.'}#{name}"
      @path = path
      @line = definition.line
      @references = definition.references - (previous ? previous.references : [])

      raise Unsupported, "#{target.name} is frozen" if @owner.frozen?
      raise Unsupported, "#{label} has a custom method definition hook" unless definition.ordinary_hook?(target)

      if previous
        raise Unsupported, "#{label} is no longer defined here" unless defined_here?

        @original = @owner.instance_method(name)
        raise Unsupported, "#{label} has a different owner" unless @original.owner.equal?(@owner)
        raise Unsupported, "#{label} has an alias that would keep the old method" if aliased?
        raise Unsupported, "#{label} was redefined elsewhere" unless @original.source_location == [path, previous.line]

        @visibility = visibility
      else
        raise Unsupported, "#{label} already exists" if defined_here?

        @visibility = definition.visibility
      end

      raise Unsupported, "#{label} is a nonpublic class method" if !@owner.equal?(target) && @visibility != :public

      @code = build(source: source, definition: definition)
      raise Unsupported, "Could not compile #{label} in isolation" unless Prism.parse(@code).success?
    rescue Unsupported => error
      raise error.at(path: path, line: definition.line)
    end

    def apply
      Kernel.eval(@code, TOPLEVEL_BINDING.dup, @path, @line)
      refresh_actions unless @original
    end

    def restore
      if @original
        @owner.send(:define_method, name, @original)
        @owner.send(@visibility, name)
      elsif defined_here?
        @owner.send(:remove_method, name)
        refresh_actions
      end
    end

    private

    def refresh_actions
      return unless @visibility == :public && defined?(AbstractController::Base)
      return unless @owner.is_a?(Class) && @owner < AbstractController::Base

      @owner.descendants.each(&:clear_action_methods!)
    end

    def build(source:, definition:)
      prefix = source.headers.join('; ')

      if source.directive
        @line -= 1
        prefix = "# frozen_string_literal: #{source.directive}\n#{prefix}"
      end

      prefix = "#{prefix}; #{@visibility}" unless @visibility == :public

      "#{prefix}; #{definition.code}\n#{'end;' * source.headers.size}"
    end

    def defined_here?
      @owner.instance_methods(false).include?(name) || @owner.private_instance_methods(false).include?(name)
    end

    def visibility
      return :private if @owner.private_method_defined?(name)
      return :protected if @owner.protected_method_defined?(name)

      :public
    end

    def aliased?
      names = @owner.instance_methods(false) + @owner.private_instance_methods(false)
      names.any? { |other| other != name && @owner.instance_method(other) == @original }
    end
  end
end
