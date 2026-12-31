# frozen_string_literal: true

module Incrementally
  class Structure
    attr_reader :entries, :lines

    def initialize
      @entries = []
      @lines = []
    end

    def record(node, kind, *values)
      entries << [kind, *values]
      lines << node.location.start_line
    end

    def record_text(kind, location)
      entries << [kind, 'heredoc', location.slice]
      lines << location.start_line
    end

    def check!(previous)
      return if entries == previous.entries

      index = entries.each_index.find { |i| entries[i] != previous.entries[i] } || entries.size
      current = entries[index]
      original = previous.entries[index]
      removed = !current || original && entries[index] == previous.entries[index + 1]
      entry = removed ? original : current
      line = removed ? previous.lines[index] : lines[index]
      detail = case entry.first
      when :scope
        original && current && original[1] == current[1] ? 'The superclass changed' : 'The class or module changed'
      when :constant
        "The definition of #{entry[1]} changed"
      else
        "The #{entry[1]} declaration changed"
      end

      raise Unsupported.new(detail, line: line).at(previous: removed)
    end
  end
end
