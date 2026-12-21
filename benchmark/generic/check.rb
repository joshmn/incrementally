# frozen_string_literal: true

require 'tmpdir'
require_relative 'source'

module CurrentPrice
  def published
    new.price
  end
end

module SavedPrice
  def published
    @price ||= instance_method(:price)
    @price.bind_call(new)
  end
end

def check(parser, file, extension)
  original = "class Quote\n  extend #{extension}\n  def price = 10\nend\n"
  edited = original.sub('10', '250')

  File.write(file, original)
  load file
  raise unless Quote.published == 10

  File.write(file, edited)
  before = parser.new(original, target: Quote)
  after = parser.new(edited, target: Quote)
  changes = after.changes_from(before)
  raise unless changes.map(&:name) == [:price]

  Incrementally::Patch.new(
    target: Quote,
    path: file,
    source: after,
    definition: changes.first,
    previous: before.definitions.fetch(changes.first.key)
  ).apply

  [Quote.new.price, Quote.published]
rescue Incrementally::Unsupported
  :reload
ensure
  Object.send(:remove_const, :Quote)
end

abort 'Run this check in a fresh Ruby process' if Object.const_defined?(:Quote, false)

Dir.mktmpdir do |root|
  file = File.join(root, 'quote.rb')
  [CurrentPrice, SavedPrice].each do |extension|
    results = [Incrementally::Source, Generic::Source, Generic::RailsSource].map do |parser|
      check(parser, file, extension)
    end

    puts [extension, *results.map(&:inspect)].join(' | ')
  end
end
