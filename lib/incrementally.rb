# frozen_string_literal: true

require 'prism'
require 'incrementally/source'
require 'incrementally/registry'

module Incrementally
  class Unsupported < StandardError; end

  def self.update(target, before, after, path: '(eval)')
    source = Source.new(after)
    raise Unsupported unless target.name == source.name.to_s

    changes = source.changes_from(Source.new(before))
    changes.each { |name, code| target.class_eval(code, path, source.lines.fetch(name)) }
    changes.keys
  end
end
