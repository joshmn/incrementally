# frozen_string_literal: true

require 'rails'
require 'active_support/log_subscriber'
require 'prism'
require 'incrementally/unsupported'
require 'incrementally/parsed_file'
require 'incrementally/patchables'
require 'incrementally/structure'
require 'incrementally/source'
require 'incrementally/definition'
require 'incrementally/patch'
require 'incrementally/autoload'
require 'incrementally/loaded_file'
require 'incrementally/captures'
require 'incrementally/registry'
require 'incrementally/log_subscriber'
require 'incrementally/watch_set'
require 'incrementally/controls'
require 'incrementally/shortcut'
require 'incrementally/code_reloader'
require 'incrementally/reload_check'
require 'incrementally/rails_adapter'
require 'incrementally/railtie'

module Incrementally
  autoload :EagerReload, 'incrementally/eager_reload'
  autoload :FileEvents, 'incrementally/file_events'
end
