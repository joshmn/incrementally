# frozen_string_literal: true

require 'incrementally'

module Generic
  module MethodChanges
    attr_reader :outside, :unknown

    def initialize(text, target: nil)
      @text = text
      @offset = 0
      @outside = []
      super
      @outside << text.byteslice(@offset..)
    end

    def changes_from(previous)
      changes = super
      if (unknown || previous.unknown) && outside != previous.outside
        raise Incrementally::Unsupported, 'Something outside an existing method changed'
      end

      changes
    end

    private

    def parse_member(node)
      super
      return unless node.is_a?(Prism::DefNode)

      @outside << [@text.byteslice(@offset...node.location.start_offset), node.name, !node.receiver.nil?]
      @offset = node.location.end_offset
    end

    def parse_call(node)
      super
    rescue Incrementally::Unsupported
      raise unless @target && !node.receiver && allow_call?(node)
      raise if %i[alias_method define_method define_singleton_method using prepend module_function
                  private protected public attr_reader attr_writer attr_accessor].include?(node.name)
      raise if captures_method?(node)

      @unknown = true
      structure.record(node, :call, node.name, @visibility, node.slice)
    end

    def allow_call?(node)
      true
    end

    def captures_method?(node)
      node.breadth_first_search do |child|
        child.is_a?(Prism::CallNode) && %i[method instance_method public_method public_instance_method].include?(child.name)
      end
    end
  end

  module RailsOnly
    private

    def allow_call?(node)
      return false if node.block || !node.arguments || !@declarations
      return false if @declarations.send(:declaration_owner, node.name)
      return false unless node.arguments.arguments.all? { |arg| @declarations.send(:literal?, arg) }

      path = @target.singleton_class.instance_method(node.name).source_location&.first
      %w[activerecord activemodel activesupport activestorage actionpack].any? do |gem|
        spec = Gem.loaded_specs[gem]
        path && spec && path.start_with?("#{spec.full_gem_path}/lib/")
      end
    rescue NameError
      false
    end
  end

  class Source < Incrementally::Source
    prepend MethodChanges
  end

  class RailsSource < Source
    prepend RailsOnly
  end
end
