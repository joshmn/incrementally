# frozen_string_literal: true

require 'rails'
require 'active_support/log_subscriber'
require 'prism'
require 'incrementally/controller_declarations'
require 'incrementally/source'
require 'incrementally/definition'
require 'incrementally/patch'
require 'incrementally/autoload'
require 'incrementally/loaded_file'
require 'incrementally/registry'
require 'incrementally/log_subscriber'
require 'incrementally/watch_set'
require 'incrementally/code_reloader'
require 'incrementally/reload_check'
require 'incrementally/rails_adapter'
require 'incrementally/railtie'

module Incrementally
  autoload :FileEvents, 'incrementally/file_events'

  class Unsupported < StandardError; end
  class ClassState < Unsupported; end
end
