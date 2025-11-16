# frozen_string_literal: true

require "rails"
require "prism"
require "incrementally/source"
require "incrementally/definition"
require "incrementally/patch"
require "incrementally/loaded_file"
require "incrementally/autoload"
require "incrementally/registry"
require "incrementally/watch_set"
require "incrementally/reloader"
require "incrementally/railtie"

module Incrementally

  class Unsupported < StandardError; end
  class ClassState < Unsupported; end
end
