# frozen_string_literal: true

require 'rails'
require 'active_support/log_subscriber'
require 'prism'
require 'incrementally/source'
require 'incrementally/definition'
require 'incrementally/patch'
require 'incrementally/autoload'
require 'incrementally/loaded_file'
require 'incrementally/registry'
require 'incrementally/log_subscriber'
require 'incrementally/watch_set'
require 'incrementally/reloader'
require 'incrementally/watcher_factory'
require 'incrementally/railtie'

module Incrementally
  autoload :FileEvents, 'incrementally/file_events'

  class Unsupported < StandardError; end
  class ClassState < Unsupported; end
end
