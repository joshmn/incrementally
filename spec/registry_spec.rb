# frozen_string_literal: true

RSpec.describe Incrementally::Registry do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      @registry = described_class.new(roots: [root])
      example.run
    ensure
      %i[Quote PriceTag].each do |name|
        Object.send(:remove_const, name) if Object.const_defined?(name, false)
      end
    end
  end

  def register(name:, code:)
    file = File.join(@root, "#{name}.rb")
    File.write(file, code)
    load(file)
    @registry.record(target: Object.const_get(name), path: file)
    file
  end

  def change(file, from: '10', to: '20')
    File.write(file, File.read(file).sub(from, to))
  end

  it 'updates an existing instance and an inherited method in place' do
    file = register(name: :Quote, code: 'class Quote; def amount = 10; end')
    instance = Quote.new
    child = Class.new(Quote).new
    change(file)
    @registry.update([file])
    expect([instance.amount, child.amount]).to eq([20, 20])
  end

  it 'preserves lookup through an included module and super' do
    file = register(name: :PriceTag, code: 'module PriceTag; def amount = super + 10; end')
    parent = Class.new { def amount = 1 }
    child = Class.new(parent) { include PriceTag }.new
    change(file)
    @registry.update([file])
    expect(child.amount).to eq(21)
  end

  it 'preserves protected visibility and actual file and line numbers' do
    file = register(name: :Quote, code: "class Quote\n  protected\n  def value = 10\nend")
    change(file)
    @registry.update([file])
    expect(Quote.protected_instance_methods(false)).to include(:value)
    expect(Quote.instance_method(:value).source_location).to eq([file, 3])
  end

  it 'rejects a method that has been aliased outside its source' do
    file = register(name: :Quote, code: 'class Quote; def amount = 10; end')
    Quote.alias_method(:value, :amount)
    change(file)
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported)
  end

  it 'rejects an inherited method definition hook' do
    register(name: :PriceTag, code: 'class PriceTag; def self.method_added(name) = nil; end')
    file = register(name: :Quote, code: 'class Quote < PriceTag; def amount = 10; end')
    change(file)
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported)
  end

  it 'preflights all files before changing any live method' do
    first = register(name: :Quote, code: 'class Quote; def amount = 10; end')
    second = register(name: :PriceTag, code: 'class PriceTag; def price = 10; end')
    change(first)
    change(second, from: 'price', to: 'total')
    expect { @registry.update([first, second]) }.to raise_error(Incrementally::Unsupported)
    expect(Quote.new.amount).to eq(10)
  end
end
