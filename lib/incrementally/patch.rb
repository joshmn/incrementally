# frozen_string_literal: true

module Incrementally

  class Patch
    attr_reader :name

    def initialize(target:, path:, source:, definition:, previous:)
      @owner = definition.owner(target)
      @name = definition.name
      @path = path
      @line = definition.line
      @original = @owner.instance_method(name)
      raise Unsupported unless @original.owner.equal?(@owner) && !@owner.frozen?
      raise Unsupported unless @original.source_location == [path, previous.line]
      raise Unsupported unless definition.ordinary_hook?(target) && !aliased?
      @visibility = visibility
      raise Unsupported if !@owner.equal?(target) && @visibility != :public
      @code = build(source: source, definition: definition)
      raise Unsupported unless Prism.parse(@code).success?
    end

    def apply
      Kernel.eval(@code, TOPLEVEL_BINDING.dup, @path, @line)
    end

    def restore
      @owner.send(:define_method, name, @original)
      @owner.send(@visibility, name)
    end

    private

    def build(source:, definition:)
      prefix = source.headers.join("; ")
      if source.directive
        @line -= 1
        prefix = "# frozen_string_literal: #{source.directive}\n#{prefix}"
      end
      prefix = "#{prefix}; #{@visibility}" unless @visibility == :public
      "#{prefix}; #{definition.code}\n#{"end;" * source.headers.size}"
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
