# frozen_string_literal: true

require 'incrementally'
require 'support/application'

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.expect_with(:rspec) { |options| options.syntax = :expect }
end
