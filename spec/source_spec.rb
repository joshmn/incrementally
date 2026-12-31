# frozen_string_literal: true

RSpec.describe Incrementally::Source do
  def changes(before, after)
    described_class.new(after).changes_from(described_class.new(before)).map(&:name)
  end

  let(:source) do
    <<~RUBY
      class Invoice < Record
        TAX = 2
        attr_reader :amount

        def total(rate: TAX)
          amount * rate
        end

        protected

        def label
          "Total"
        end
      end
    RUBY
  end

  it 'accepts method body edits and new arguments' do
    expect(changes(source, source.sub('amount * rate', 'amount + rate'))).to eq([:total])
    expect(changes(source, source.sub('rate: TAX', 'rate: 1'))).to eq([:total])
  end

  it 'rejects a singleton method defined twice' do
    code = 'class Order; class << self; def tax = 1; end; def self.tax = 2; end'
    expect { described_class.new(code) }.to raise_error(Incrementally::Unsupported)
  end

  [
    'class << other; def tax = 1; end', 'class << self; attr_reader :tax; end', 'class << self; def self.tax = 1; end',
    'class Failure < StandardError; end', 'if fast?; MODE = 1; end', '[1, 2].each { |n| add(n) }', 'Registry.add(self)',
    'alias subtotal total', 'alias_method :subtotal, :total', 'include Accounting', 'prepend Logger',
    'validates :amount, presence: true', 'has_many :items', 'define_method(:dynamic) { 1 }', 'DEFAULT = Pricing.price',
    'SAVED = instance_method(:total)', 'class << self; end', 'private :total', 'TABLE = {}', "CODE = 'USD'",
    '[[]].freeze', 'Row = Struct.new(:fee) { def double = fee * 2 }', "LABEL = <<~TEXT\n  old\nTEXT\n"
  ].each do |body|
    it "patches next to #{body.lines.first.strip} until it changes" do
      code = "class Order; def total = 1; #{body}\nend"
      expect(changes(code, code.sub('total = 1', 'total = 5'))).to eq([:total])
      expect { changes(code, 'class Order; def total = 1; end') }.to raise_error(Incrementally::Unsupported)
    end
  end

  it 'reads a method declared private in place' do
    code = 'class Order; private def total = 1; end'
    expect(changes(code, code.sub('1', '2'))).to eq([:total])
    expect { changes(code, code.sub('private ', '')) }.to raise_error(Incrementally::Unsupported, /visibility/)
  end

  it 'leaves module_function to Rails' do
    expect { described_class.new('module Order; module_function; def total = 1; end') }.to raise_error(Incrementally::Unsupported)
  end

  it 'edits a method next to one that keeps class state' do
    code = 'class Order; def self.rates = @rates ||= {}; def total = 1; end'
    expect(changes(code, code.sub('1', '2'))).to eq([:total])
  end

  it 'reloads if the visibility of an existing singleton method changes' do
    code = 'class Order; class << self; private; def tax = 1; end; end'
    expect { changes(code, code.sub('private', 'public')) }.to raise_error(Incrementally::Unsupported, /visibility/)
  end

  it 'finds new methods and existing methods that moved' do
    expect(changes(source, source.sub('protected', "def due = true\n  protected"))).to eq(%i[due label])
  end

  it 'updates later method locations when lines move' do
    expect(changes(source, source.sub('amount * rate', "value = amount\n    value * rate"))).to eq(%i[total label])
  end

  it 'supports a receiver and an instance method sharing a name' do
    code = 'class X; def self.x = 1; def x = 2; end'
    expect(changes(code, code.sub('2', '3'))).to eq([:x])
  end

  it 'rejects dynamic owners of qualified class declarations' do
    expect { described_class.new('class lookup()::Quote; def price = 1; end') }.to raise_error(Incrementally::Unsupported)
  end

  it 'keeps nested and qualified names in order without treating absolute paths as relative' do
    source = described_class.new('module Billing; class Cart::Quote; end; end')
    expect(source.names).to eq(%i[Billing Cart Quote])
    expect { described_class.new('module Billing; class ::Quote; end; end') }.to raise_error(Incrementally::Unsupported)
  end

  it 'allows a method alongside a no-op and a frozen literal table' do
    code = 'class X; TABLE = { free: { rate: 1 }.freeze }.freeze; def skip; end; def cost = 2; end'
    expect(changes(code, code.sub('2', '3'))).to eq([:cost])
  end

  it 'accepts immutable scalar values and integer ranges without evaluating them' do
    code = 'class X; TABLE = [true, false, nil, 0.5, /abc/i, 1..5].freeze; def cost = 2; end'
    expect(changes(code, code.sub('2', '3'))).to eq([:cost])
    expect { changes(code, code.sub('abc', 'def')) }.to raise_error(Incrementally::Unsupported, /TABLE changed/)
    expect { changes(code, code.sub('abc', '#{pattern}')) }.to raise_error(Incrementally::Unsupported)
    expect { changes(code, code.sub('1..5', '1..limit')) }.to raise_error(Incrementally::Unsupported)
  end

  it 'recognizes Rails delegation on ordinary classes and modules' do
    { 'class' => Class.new, 'module' => Module.new }.each do |kind, target|
      code = "#{kind} X; delegate :name, to: :account; def cost = 2; end"
      before = described_class.new(code, target: target)
      after = described_class.new(code.sub('2', '3'), target: target)
      expect(after.changes_from(before).map(&:name)).to eq([:cost])
      expect { described_class.new(code.sub('cost', 'name'), target: target) }.to raise_error(Incrementally::Unsupported)
    end
  end

  it 'rejects changes inside a frozen literal table' do
    code = 'class X; TABLE = { free: 1 }.freeze; def cost = 2; end'
    expect { changes(code, code.sub('1', '4')) }.to raise_error(Incrementally::Unsupported)
  end

  it 'accepts frozen arrays of immutable values and reloads when a value changes' do
    code = 'class X; ZONES = [:us, [:ca].freeze].freeze; def price = 10; end'
    expect(changes(code, code.sub('10', '20'))).to eq([:price])
    expect { changes(code, code.sub(':ca', ':mx')) }.to raise_error(Incrementally::Unsupported)
  end

  it 'accepts frozen string literals and explicitly frozen strings' do
    code = "class X; CODE = 'USD'.freeze; def cost = 2; end"
    expect(changes(code, code.sub('2', '3'))).to eq([:cost])
    code = "# frozen_string_literal: true\nclass X; CODE = 'USD'; def cost = 2; end"
    expect(changes(code, code.sub('2', '3'))).to eq([:cost])
  end

  %w[attr_reader attr_writer attr_accessor].each do |macro|
    it "rejects methods that compete with #{macro}" do
      method = macro == 'attr_reader' ? 'def cost = 2' : 'def cost=(value); @cost = value; end'
      before = "class X; #{macro} :other, :cost; #{method}; end"
      after = "class X; #{method}; #{macro} :other, :cost; end"
      expect { changes(before, after) }.to raise_error(Incrementally::Unsupported)
      expect { changes(after, before) }.to raise_error(Incrementally::Unsupported)
    end
  end

  it 'allows separate writers and class methods alongside readers' do
    code = 'class X; attr_reader :cost; def cost=(value); @cost = value; end; def self.cost = 2; end'
    expect(changes(code, code.sub('2', '3'))).to eq([:cost])
  end

  it 'supports UTF-8 byte offsets' do
    code = "class X; def sign = '€'; def yen = '¥'; end"
    expect(changes(code, code.sub('¥', '￥'))).to eq([:yen])
  end

  [
    "def label = <<~TEXT\nold\nTEXT",
    "def label = <<~TEXT; def price\nold\nTEXT\n10\nend",
    "LABEL = <<~TEXT.freeze\nold\nTEXT"
  ].each do |expression|
    it "reloads when a heredoc falls outside a method in #{expression.lines.first.strip}" do
      code = "class X\n#{expression}\nend"
      expect { changes(code, code.sub('old', 'new')) }.to raise_error(Incrementally::Unsupported, /heredoc/) do |error|
        expect(error.line).to eq(2)
      end
    end
  end

  it 'still patches ordinary instance variables and ignores variable names in strings' do
    code = 'class X; def self.label = "@price"; def price = @price ||= 10; end'
    expect(changes(code, code.sub('10', '20'))).to eq([:price])
  end

  it 'checks both versions for class state and skips edits that only change comments' do
    original = 'class X; def self.total = 10; end'
    cached = original.sub('10', '@total ||= 10')

    expect { changes(original, cached) }.to raise_error(Incrementally::ClassState)
    expect { changes(cached, original) }.to raise_error(Incrementally::ClassState)
    expect(changes(cached, "#{cached} # cached")).to be_empty
  end

  [
    'def self.total = @total ||= 10',
    'def self.total = @prices[:total] ||= 10',
    'def self.total(price = @price) = price || 10',
    'def self.total; fetch; rescue KeyError; @fallback ||= 10; end',
    'def total; fetch; ensure; @@last = 10; end',
    'def self.total = instance_variable_get(:@total) || 10',
    'def total = self.class.instance_variable_get(:@total) || 10',
    'def total = X.instance_variable_set(:@total, 10)',
    'def total = @@total ||= 10'
  ].each do |method|
    it "rejects edits that could reuse class state in #{method}" do
      before = "class X; #{method}; end"
      expect { changes(before, before.sub('10', '20')) }.to raise_error(Incrementally::Unsupported)
    end
  end

  {
    'superclass' => ['Record', 'Base'],
    'renamed method' => ['total', 'subtotal'],
    'method removal' => ["def label\n    \"Total\"\n  end", ''],
    'visibility' => ['protected', 'private'],
    'constant' => ['TAX = 2', 'TAX = 3'],
    'class name' => ['Invoice', 'Receipt'],
    'syntax error' => ['amount * rate', 'amount * ('],
    'magic directive' => ['class Invoice', "# frozen_string_literal: true\nclass Invoice"]
  }.each do |mutation, (from, to)|
    it "rejects changes to #{mutation}" do
      expect { changes(source, source.sub(from, to)) }.to raise_error(Incrementally::Unsupported)
    end
  end

  it 'rejects a method defined twice' do
    expect { described_class.new('class Order; def total = 1; def total = 5; end') }.to raise_error(Incrementally::Unsupported)
  end
end
