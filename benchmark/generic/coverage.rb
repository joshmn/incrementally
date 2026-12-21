# frozen_string_literal: true

require 'active_record'
require_relative 'source'

def model?(text)
  record = Prism.parse(text).value.breadth_first_search do |node|
    node.is_a?(Prism::ClassNode) && %w[ApplicationRecord ActiveRecord::Base].include?(node.superclass&.slice&.delete_prefix('::'))
  end

  record && record.body&.breadth_first_search { |node| node.is_a?(Prism::DefNode) }
end

def candidate?(parser, text, target)
  source = parser.new(text, target: target)
  source.definitions.any? && !source.class_state?
rescue Incrementally::Unsupported
  false
end

abort 'Pass at least one Rails application directory' if ARGV.empty?

target = Class.new(ActiveRecord::Base)
parsers = [Incrementally::Source, Generic::Source, Generic::RailsSource]
puts 'App | Files | Current | Generic | Rails only'

ARGV.each do |root|
  files = Dir[File.join(root, 'app/models/**/*.rb')]
  abort "No model files in #{root}" if files.empty?

  models = files.map { |file| File.read(file) }.select { |text| model?(text) }
  counts = parsers.map { |parser| models.count { |text| candidate?(parser, text, target) } }
  puts [File.basename(root), models.size, *counts].join(' | ')
end
