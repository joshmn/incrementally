# frozen_string_literal: true

require "prism"
require "incrementally/source"
require "incrementally/definition"
require "incrementally/patch"
require "incrementally/registry"
require "incrementally/watch_set"

module Incrementally

  class Unsupported < StandardError; end
end
