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

  it 'allows a method alongside a no-op and a frozen literal table' do
    code = 'class X; TABLE = { free: { rate: 1 }.freeze }.freeze; def skip; end; def cost = 2; end'
    expect(changes(code, code.sub('2', '3'))).to eq([:cost])
  end

  it 'rejects changes inside a frozen literal table' do
    code = 'class X; TABLE = { free: 1 }.freeze; def cost = 2; end'
    expect { changes(code, code.sub('1', '4')) }.to raise_error(Incrementally::Unsupported)
  end

  it 'rejects a constant initialized by a method call inside a frozen table' do
    code = 'class X; TABLE = { fee: Pricing.rate }.freeze; def cost = 2; end'
    expect { changes(code, code.sub('2', '3')) }.to raise_error(Incrementally::Unsupported)
  end

  ['{}', '{ free: {} }.freeze', "'USD'", "{ currency: 'USD' }.freeze"].each do |value|
    it "rejects constants with mutable values like #{value}" do
      code = "class X; TABLE = #{value}; def cost = 2; end"
      expect { changes(code, code.sub('2', '3')) }.to raise_error(Incrementally::Unsupported)
    end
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

  [
    'alias subtotal total', 'alias_method :subtotal, :total', 'include Accounting',
    'prepend Logger', 'validates :amount, presence: true', 'before_save :calculate',
    'delegate :name, to: :buyer', 'has_many :items', 'define_method(:dynamic) { 1 }',
    'DEFAULT = Pricing.price', 'SAVED = instance_method(:total)', 'class << self; end',
    'def total = 5', 'private :total', "def other; <<~TEXT\nhi\nTEXT\nend"
  ].each do |expression|
    it "rejects files containing #{expression.lines.first.strip}" do
      code = source.sub('protected', "#{expression}\n  protected")
      expect { changes(code, code.sub('amount * rate', '1')) }.to raise_error(Incrementally::Unsupported)
    end
  end
end
