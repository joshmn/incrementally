# frozen_string_literal: true

require 'singleton'
require 'delegate'
require 'active_model'

RSpec.describe Incrementally::Lifetime do
  names = %i[Quote PriceTag Receipt Ledger]

  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      @registry = Incrementally::Registry.new(roots: [root])
      example.run
    ensure
      names.each { |name| Object.send(:remove_const, name) if Object.const_defined?(name, false) }
    end
  end

  def register(name, code)
    file = File.join(@root, "#{name}.rb")
    File.write(file, code)
    load(file)
    @registry.record(target: Object.const_get(name), path: file)
    file
  end

  def edit_quote(*others)
    file = register(:Quote, 'class Quote; def self.amount = 10; end')
    others.each { |name, code| register(name, code) }
    File.write(file, File.read(file).sub('10', '20'))
    @registry.update([file])
  end

  memo = 'def price = @price ||= Quote.amount'

  {
    'a plain object' => [[:PriceTag, "class PriceTag; #{memo}; end"]],
    'an assignment in initialize' => [[:PriceTag, 'class PriceTag; def initialize = @price = Quote.amount; end']],
    'a decorator' => [[:PriceTag, "class PriceTag < SimpleDelegator; #{memo}; end"]],
    'a value set inside a block' => [[:PriceTag, 'class PriceTag; def price = tap { @price = Quote.amount }; end']],
    'a module included by a plain class' => [[:PriceTag, "module PriceTag; #{memo}; end"], [:Receipt, 'class Receipt; include PriceTag; end']],
    'an object memoized by another short-lived object' => [
      [:PriceTag, "class PriceTag; #{memo}; end"], [:Receipt, 'class Receipt; def tag = @tag ||= PriceTag.new; end']
    ],
    'an object created in a scope or callback lambda' => [
      [:PriceTag, "class PriceTag; #{memo}; end"],
      [:Receipt, 'class Receipt; def self.scope(*) = nil; scope :recent, -> { PriceTag.new }; end']
    ]
  }.each do |description, others|
    it "patches when the result is memoized by #{description}" do
      expect(edit_quote(*others)).to eq([:amount])
      expect(Quote.amount).to eq(20)
    end
  end

  tag = [:PriceTag, "class PriceTag; #{memo}; end"]

  {
    'a constant' => [tag, [:Receipt, 'class Receipt; TAG = PriceTag.new; end']],
    'a constant built by a factory' => [
      [:PriceTag, "class PriceTag; def self.build = new; #{memo}; end"], [:Receipt, 'class Receipt; TAG = PriceTag.build; end']
    ],
    'its own constant' => [[:PriceTag, "class PriceTag; #{memo}; DEFAULT = new; end"]],
    'a frozen list' => [tag, [:Receipt, 'class Receipt; TAGS = [PriceTag.new].freeze; end']],
    'a class variable' => [tag, [:Receipt, 'class Receipt; @@tag = PriceTag.new; end']],
    'a global' => [tag, [:Receipt, 'class Receipt; def tag = $receipt_tag = PriceTag.new; end']],
    'class state' => [tag, [:Receipt, 'class Receipt; def self.tag = @tag ||= PriceTag.new; end']],
    'a class level cache' => [[:PriceTag, "class PriceTag; def self.for(key) = tags[key] ||= new; def self.tags = @tags ||= {}; #{memo}; end"]],
    'a class level cache in class << self' => [
      [:PriceTag, "class PriceTag; class << self; def for(key) = tags[key] ||= new; def tags = @tags ||= {}; end; #{memo}; end"]
    ],
    'a shared collection' => [tag, [:Receipt, 'class Receipt; TAGS = []; def add = TAGS << PriceTag.new; end']],
    'a shared hash' => [tag, [:Receipt, 'class Receipt; TAGS = {}; def tag = TAGS[:a] ||= PriceTag.new; end']],
    'a declaration' => [tag, [:Receipt, 'class Receipt; def self.before_save(*) = nil; before_save PriceTag.new; end']],
    'a singleton' => [[:PriceTag, "class PriceTag; include Singleton; #{memo}; end"]],
    'a validator' => [[:PriceTag, "class PriceTag < ActiveModel::Validator; #{memo}; end"]],
    'a subclass in a constant' => [tag, [:Receipt, 'class Receipt < PriceTag; DEFAULT = new; end']],
    'an object a constant holds' => [
      tag, [:Receipt, 'class Receipt; def tag = @tag ||= PriceTag.new; end'], [:Ledger, 'class Ledger; RECEIPT = Receipt.new; end']
    ],
    'two objects that hold each other and a constant' => [
      [:PriceTag, "class PriceTag; #{memo}; def receipt = @receipt = Receipt.new; end"],
      [:Receipt, 'class Receipt; def tag = @tag ||= PriceTag.new; end'], [:Ledger, 'class Ledger; RECEIPT = Receipt.new; end']
    ],
    'a module extended by a class' => [[:PriceTag, "module PriceTag; #{memo}; end"], [:Receipt, 'class Receipt; extend PriceTag; end']],
    'a module that extends itself' => [[:PriceTag, "module PriceTag; extend self; #{memo}; end"]]
  }.each do |description, others|
    it "reloads when the memoizing object is kept by #{description}" do
      expect { edit_quote(*others) }.to raise_error(Incrementally::Unsupported, /amount/)
      expect(Quote.amount).to eq(10)
    end
  end

  it 'notices an object retained by a file loaded after an earlier patch' do
    file = register(:Quote, 'class Quote; def self.amount = 10; end')
    register(*tag)
    File.write(file, File.read(file).sub('10', '20'))
    expect(@registry.update([file])).to eq([:amount])
    register(:Receipt, 'class Receipt; TAG = PriceTag.new; end')
    File.write(file, File.read(file).sub('20', '30'))
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported)
  end

  it 'patches a method memoized by its own object' do
    file = register(:Quote, 'class Quote; def total = @total ||= amount; def amount = 10; end')
    File.write(file, File.read(file).sub('10', '20'))
    expect(@registry.update([file])).to eq([:amount])
    expect(Quote.new.total).to eq(20)
  end

  it 'still reloads for a saved Method object' do
    file = register(:Quote, 'class Quote; def callback = @callback ||= method(:amount); def amount = 10; end')
    File.write(file, File.read(file).sub('10', '20'))
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported)
  end
end
