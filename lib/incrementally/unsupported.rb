# frozen_string_literal: true

module Incrementally
  class Unsupported < StandardError
    attr_reader :detail, :line, :path

    def initialize(detail = nil, line: nil, path: nil)
      @detail = detail
      @line = line
      @path = path
      super(detail)
    end

    def at(path: nil, line: nil, detail: nil, previous: false)
      @path ||= path
      @line ||= line
      @detail ||= detail
      @previous = true if previous
      self
    end

    def reason
      :unsupported_edit
    end

    def payload
      { detail: detail, path: path, line: line, previous: @previous }.compact
    end
  end

  class ClassState < Unsupported
    def reason
      :class_state
    end
  end

  class OptedOut < Unsupported
    def reason
      :opted_out
    end
  end
end
