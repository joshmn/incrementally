# frozen_string_literal: true

require "prism"
require "incrementally/source"
require "incrementally/definition"
require "incrementally/patch"
require "incrementally/registry"
module Incrementally

  class Unsupported < StandardError; end
end
