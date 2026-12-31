# frozen_string_literal: true

module Incrementally
  class Patch
    INHERITS = Module.instance_method(:<=)
    SINGLETON = Kernel.instance_method(:singleton_class)
    HOOKS = %i[method_added singleton_method_added inherited included prepended extended
               append_features prepend_features extend_object].freeze

    attr_reader :owner, :name, :label, :path, :references

    def initialize(target:, path:, source:, definition:, previous:)
      target = target.const_get(:ClassMethods, false) if definition.concern_method?
      @host = target
      @owner = definition.owner(target)
      @name = definition.name
      @label = "#{target.name}#{@owner.equal?(target) ? '#' : '.'}#{name}"
      @path = path
      @line = definition.line
      @references = definition.references - (previous ? previous.references : [])

      raise Unsupported, "#{target.name} is frozen" if @owner.frozen?
      if @owner.singleton_class? && HOOKS.include?(name)
        raise Unsupported, "#{label} can run when another class or method is defined"
      end
      raise Unsupported, "#{label} has a custom method definition hook" unless definition.ordinary_hook?(target)

      if previous
        raise Unsupported, "#{label} is no longer defined here" unless defined_here?

        @original = @owner.instance_method(name)
        raise Unsupported, "#{label} has a different owner" unless @original.owner.equal?(@owner)
        raise Unsupported, "#{label} has an alias that would keep the old method" if aliased?
        raise Unsupported, "#{label} was redefined elsewhere" unless @original.source_location == [path, previous.line] && written_with_def?
        raise Unsupported, "#{label} has a different signature in memory" unless @original.parameters == previous.signature

        @visibility = visibility
      else
        raise Unsupported, "#{label} already exists" if defined_here?

        @visibility = definition.visibility
        Patchables.check_addition!(@owner, name, @visibility)
      end

      if !@owner.equal?(target) && @visibility != :public && definition.context != :singleton_class
        raise Unsupported, "#{label} is a nonpublic class method"
      end

      @code = build(source: source, definition: definition)
      raise Unsupported, "Could not parse #{label} in isolation" unless Prism.parse_success?(@code)
    rescue Unsupported => error
      raise error.at(path: path, line: definition.line)
    end

    def applies_to?(host)
      return true if INHERITS.bind_call(host, @owner)
      return false if @owner.is_a?(Class) && !@owner.singleton_class?

      INHERITS.bind_call(SINGLETON.bind_call(host), @owner)
    end

    def mixes_in?(mod)
      return false if mod.is_a?(Class)

      INHERITS.bind_call(@host, mod) || INHERITS.bind_call(SINGLETON.bind_call(@host), mod)
    end

    def apply
      Kernel.eval(@code, TOPLEVEL_BINDING.dup, @path, @line)
      Patchables.refresh(@owner) if !@original && @visibility == :public
    end

    def restore
      if @original
        @owner.send(:define_method, name, @original)
        @owner.send(@visibility, name)
      elsif defined_here?
        @owner.send(:remove_method, name)
        Patchables.refresh(@owner) if @visibility == :public
      end
    end

    private

    def build(source:, definition:)
      headers = source.headers.dup
      headers << 'module ClassMethods' if definition.context == :module
      headers << 'ClassMethods.module_eval do' if definition.context == :block
      headers << 'class << self' if definition.context == :singleton_class
      prefix = headers.join('; ')

      if source.directive
        @line -= 1
        prefix = "# frozen_string_literal: #{source.directive}\n#{prefix}"
      end

      prefix = "#{prefix}; #{@visibility}" unless @visibility == :public

      "#{prefix}; #{definition.code}\n#{'end;' * headers.size}"
    end

    def defined_here?
      @owner.instance_methods(false).include?(name) || @owner.private_instance_methods(false).include?(name)
    end

    def written_with_def?
      return true unless defined?(RubyVM::InstructionSequence)

      code = RubyVM::InstructionSequence.of(@original)
      code.nil? || code.base_label == name.name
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
