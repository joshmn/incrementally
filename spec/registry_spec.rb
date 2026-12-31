# frozen_string_literal: true

RSpec.describe Incrementally::Registry do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      @registry = described_class.new(roots: [root])
      example.run
    ensure
      %i[Quote PriceTag Receipt].each do |name|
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

  it 'keeps Ruby string semantics when comments look like directives' do
    file = register(name: :Quote, code: <<~CODE)
      # TODO: revisit
      class Quote
        # frozen_string_literal: true
        def amount = ['10', '10'.frozen?]
      end
    CODE
    frozen = Quote.new.amount.last
    change(file)
    @registry.update([file])

    expect(Quote.new.amount).to eq(['20', frozen])
  end

  it 'skips a comment edit in a file it cannot patch and keeps rejecting code edits there' do
    file = register(name: :Quote, code: <<~CODE)
      class Quote
        def self.amount = @amount ||= 10 # old
      end
    CODE
    change(file, from: 'old', to: 'new')

    expect(@registry.update([file])).to be_empty
    expect(@registry.modified_paths).to be_empty

    change(file)
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported)
  end

  it 'leaves a method alone when only its comment changed and patches the next edit' do
    file = register(name: :Quote, code: "class Quote\n  def amount\n    10 # old\n  end\nend")
    original = Quote.instance_method(:amount)
    change(file, from: 'old', to: 'new')

    expect(@registry.update([file])).to be_empty
    expect(Quote.instance_method(:amount)).to eq(original)

    change(file)
    expect(@registry.update([file])).to eq([:amount])
    expect(Quote.new.amount).to eq(20)
  end

  it 'moves methods when a new comment shifts them and rejects the shift in a file it cannot patch' do
    file = register(name: :Quote, code: "class Quote\n  def amount = 10\nend")
    other = register(name: :PriceTag, code: "module PriceTag\n  module_function\n  def label = 10\nend")
    change(file, from: 'class Quote', to: "# new\nclass Quote")
    change(other, from: 'module PriceTag', to: "# new\nmodule PriceTag")

    expect(@registry.update([file])).to eq([:amount])
    expect(Quote.instance_method(:amount).source_location).to eq([file, 3])
    expect { @registry.update([other]) }.to raise_error(Incrementally::Unsupported)
  end

  it 'still respects the opt-out when only a comment changed' do
    file = register(name: :Quote, code: 'class Quote; end # old')
    change(file, from: 'class', to: "# incrementally: off\nclass")
    expect { @registry.update([file]) }.to raise_error(Incrementally::OptedOut)
  end

  it 'leaves a saved Method alone while an existing caller picks up the new definition' do
    file = register(name: :Quote, code: 'class Quote; def amount = 10; end')
    quote = Quote.new
    saved = quote.method(:amount)
    caller = -> { quote.amount }
    original = caller.call
    change(file)
    @registry.update([file])

    expect([original, caller.call, saved.call]).to eq([10, 20, 10])
  end

  it 'patches a method with a rescue clause on an existing instance' do
    file = register(name: :Quote, code: 'class Quote; def amount; raise ArgumentError; rescue ArgumentError; 10; end; end')
    quote = Quote.new
    change(file)
    @registry.update([file])

    expect(quote.amount).to eq(20)
  end

  it 'patches the contents of multiple heredocs together in a module method' do
    file = register(name: :PriceTag, code: <<~'CODE')
      module PriceTag
        def self.labels(currency)
          [<<~LEFT, <<~'RIGHT']
            €10 #{currency}
          LEFT
            #{currency}
          RIGHT
        end
      end
    CODE
    change(file)

    expect(@registry.update([file])).to eq([:labels])
    expect(PriceTag.labels('EUR')).to eq(["€20 EUR\n", '#{currency}' + "\n"])
  end

  it 'includes nested heredocs when replacing an instance method' do
    file = register(name: :Quote, code: <<~'CODE')
      class Quote
        def amount
          <<~TEXT
            Cost: #{<<~PRICE.strip}
              10
            PRICE
          TEXT
        end
      end
    CODE
    quote = Quote.new
    change(file)
    @registry.update([file])

    expect(quote.amount).to eq("Cost: 20\n")
  end

  it 'preserves the lexical nesting of a qualified class name' do
    register(name: :PriceTag, code: 'module PriceTag; end')
    file = register(name: 'PriceTag::Button', code: 'class PriceTag::Button; def label = [Module.nesting, 10]; end')
    button = PriceTag::Button.new
    change(file)
    @registry.update([file])
    expect(button.label).to eq([[PriceTag::Button], 20])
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

  it 'changes the arguments of a class method and adds a new class method' do
    file = register(name: :Quote, code: 'class Quote; def self.fee = 10; end')
    File.write(file, 'class Quote; def self.fee(tax: 1) = base + tax; def self.base = 20; end')
    @registry.update([file])

    expect(Quote.fee).to eq(21)
    expect(Quote.fee(tax: 2)).to eq(22)
    expect(Quote.method(:fee).parameters).to eq([[:key, :tax]])
  end

  it 'preserves singleton nesting, visibility, super and distinct instance methods on repeated saves' do
    register(name: :PriceTag, code: 'class PriceTag; def self.tax = 1; end')
    file = register(name: :Quote, code: <<~CODE)
      class Quote < PriceTag
        def tax = 2
        class << self
          def tax = [super + fee, Module.nesting, __LINE__]
          private
          def fee = 10
        end
      end
    CODE
    change(file)
    expect(@registry.update([file])).to eq([:fee])
    change(file, from: 'super + fee', to: 'super + fee + 3')
    expect(@registry.update([file])).to eq([:tax])
    expect(Quote.tax).to eq([24, [Quote.singleton_class, Quote], 4])
    expect(Quote).not_to respond_to(:fee)
    expect(Quote.new.tax).to eq(2)
  end

  it 'leaves tables of cached singleton state to Rails' do
    file = register(name: :Quote, code: 'class Quote; class << self; def amount = @amount ||= 10; end; end')
    change(file)
    expect { @registry.update([file]) }.to raise_error(Incrementally::ClassState)
  end

  it 'handles a single batch that edits both the mixin and its host without including it again' do
    mod = register(name: :PriceTag, code: 'module PriceTag; def amount = 10; end')
    host = register(name: :Quote, code: 'class Quote; include PriceTag; def total = amount + 10; end')
    instance = Quote.new
    change(mod)
    change(host)
    expect(@registry.update([mod, host])).to eq(%i[amount total])
    expect(instance.total).to eq(40)
    expect(Quote.ancestors.count(PriceTag)).to eq(1)
  end

  it 'patches a class that includes a module it has no source for' do
    Object.const_set(:PriceTag, Module.new)
    file = register(name: :Quote, code: 'class Quote; include PriceTag; def total = 10; end')
    change(file)
    expect(@registry.update([file])).to eq([:total])
  end

  it 'rejects a different signature even when the file and line still match' do
    file = register(name: :Quote, code: 'class Quote; def fee(amount:) = 10; end')
    Quote.class_eval('def fee(amount) = 15', file, 1)
    change(file)

    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported, /signature/)
    expect(Quote.new.fee(1)).to eq(15)
  end

  it 'checks the previous signature across successive edits and forwarding' do
    file = register(name: :Quote, code: 'class Quote; def fee(...) = 10; end')
    change(file, from: 'fee(...) = 10', to: 'fee(amount, tax: 2, **options, &block) = amount + tax')
    @registry.update([file])
    change(file, from: 'amount + tax', to: 'amount - tax')
    @registry.update([file])

    expect(Quote.new.fee(10)).to eq(8)
  end

  it 'adds protected and private methods to existing instances' do
    file = register(name: :Quote, code: 'class Quote; end')
    quote = Quote.new
    File.write(file, 'class Quote; protected; def fee = 10; private; def tax = 5; end')
    @registry.update([file])

    expect(quote.send(:fee)).to eq(10)
    expect(quote.send(:tax)).to eq(5)
    expect(Quote.protected_instance_methods(false)).to include(:fee)
    expect(Quote.private_instance_methods(false)).to include(:tax)
  end

  it 'leaves an externally defined method alone when a new definition collides with it' do
    file = register(name: :Quote, code: 'class Quote; end')
    Quote.define_method(:fee) { 10 }
    File.write(file, 'class Quote; def fee = 20; end')

    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported)
    expect(Quote.new.fee).to eq(10)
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

  it 'rejects a new definition hook before applying other changes in the batch' do
    file = register(name: :Quote, code: 'class Quote; class << self; def amount = 10; end; end')
    change(file, to: '20; def method_added(name) = raise')
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported, /method_added/)
    expect(Quote.amount).to eq(10)
    expect(Quote.method(:method_added).owner).to eq(Module)
  end

  it 'preflights all files before changing any live method' do
    first = register(name: :Quote, code: 'class Quote; def amount = 10; end')
    second = register(name: :PriceTag, code: 'class PriceTag; def price = 10; end')
    change(first)
    change(second, from: 'price', to: 'total')
    expect { @registry.update([first, second]) }.to raise_error(Incrementally::Unsupported)
    expect(Quote.new.amount).to eq(10)
  end

  [
    'class PriceTag; PRICE = Quote.amount; end',
    'class PriceTag; PRICE = Quote.method(:amount); end',
    'class PriceTag; def self.table_name = Quote.amount; end',
    'class PriceTag; class << self; attr_accessor :table_name; end; self.table_name = Quote.amount; end',
    'class PriceTag; @price = Quote.amount; end',
    'class PriceTag; @@price = Quote.amount; end',
    'class PriceTag; PRICE = Quote.public_send(:amount); end',
    'class PriceTag; def self.price = @price ||= Quote.amount; end',
    'class PriceTag; def self.price = 1; end; PriceTag::PRICE = Quote.amount'
  ].each do |consumer|
    it "detects a retained result in #{consumer}" do
      file = register(name: :Quote, code: 'class Quote; def self.amount = 10; end')
      saved = register(name: :PriceTag, code: consumer)
      change(file)
      expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported) do |error|
        expect(error.path).to eq(saved)
        expect(error.line).to eq(1)
        expect(error.detail).to include('amount')
      end
      expect(Quote.amount).to eq(10)
    end
  end

  ['alias cost amount', 'alias_method :cost, :amount'].each do |declaration|
    it "detects #{declaration} on the host" do
      file = register(name: :Quote, code: 'module Quote; def amount = 10; end')
      register(name: :PriceTag, code: "class PriceTag; include Quote; #{declaration}; end")
      change(file)

      expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported, /amount/)
      expect(PriceTag.new.cost).to eq(10)
    end
  end

  it 'checks a constant calculated by a class method supplied by a concern' do
    file = register(name: :Quote, code: 'module Quote; extend ActiveSupport::Concern; class_methods do; def fee = 10; end; end')
    register(name: :PriceTag, code: 'class PriceTag; include Quote; FEE = fee; end')
    change(file)
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported, /fee/)
  end

  it 'follows helpers of a cached method and handles cycles in the source' do
    file = register(name: :Quote, code: 'class Quote; def self.fee = helper; def self.helper = false ? fee : 10; end')
    register(name: :PriceTag, code: 'class PriceTag; FEE = Quote.fee; end')
    change(file)
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported, /helper/)
  end

  it 'recognizes an explicit call through a host of an included module' do
    file = register(name: :Quote, code: 'module Quote; def amount = 10; end')
    register(name: :PriceTag, code: 'class PriceTag; include Quote; FEE = PriceTag.new.amount; end')
    change(file)
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported, /amount/)
  end

  it 'keeps checks for the same method name on different owners separate' do
    first = register(name: :Quote, code: 'class Quote; def self.amount = 10; end')
    second = register(name: :PriceTag, code: 'class PriceTag; def self.amount = 10; end')
    saved = register(name: :Receipt, code: 'class Receipt; PRICE = PriceTag.amount; end')
    change(first)
    change(second)
    expect(@registry.update([first])).to eq([:amount])
    expect { @registry.update([second]) }.to raise_error(Incrementally::Unsupported) do |error|
      expect(error.path).to eq(saved)
    end
  end

  it 'does not invoke application comparisons or custom names while checking other classes' do
    file = register(name: :Quote, code: 'class Quote; def self.amount = 10; end')
    register(name: :PriceTag, code: 'class PriceTag; VALUE = 1; def self.name = raise; def self.<=(other) = raise; end')
    change(file)
    expect(@registry.update([file])).to eq([:amount])
  end

  it 'ignores a matching method name on a different receiver and ordinary live calls' do
    file = register(name: :Quote, code: 'class Quote; def self.amount = 10; end')
    register(name: :PriceTag, code: 'class PriceTag; def self.amount = 1; PRICE = amount; def cost = Quote.amount; end')
    change(file)
    expect(@registry.update([file])).to eq([:amount])
    expect(PriceTag.new.cost).to eq(20)
  end

  it 'forgets stale consumers on a full reload and notices consumers loaded later' do
    file = register(name: :Quote, code: 'class Quote; def self.amount = 10; end')
    change(file)
    @registry.update([file])
    register(name: :PriceTag, code: 'class PriceTag; PRICE = Quote.amount; end')
    change(file, from: '20', to: '30')
    expect { @registry.update([file]) }.to raise_error(Incrementally::Unsupported)
    @registry.clear
    Object.send(:remove_const, :PriceTag)
    Object.send(:remove_const, :Quote)
    file = register(name: :Quote, code: 'class Quote; def self.amount = 10; end')
    change(file)
    expect(@registry.update([file])).to eq([:amount])
  end

  it 'rolls back prior patches if another definition fails while applying' do
    first = register(name: :Quote, code: 'class Quote; private; def amount = 10; end')
    second = register(name: :PriceTag, code: 'class PriceTag; def price = 10; end')
    change(first, from: '10', to: '20; def discount = 3')
    change(second)
    failure = TracePoint.new(:call) do |event|
      if event.defined_class == Incrementally::Patch && event.method_id == :apply && event.self.name == :price
        raise 'interrupted'
      end
    end
    expect { failure.enable { @registry.update([first, second]) } }.to raise_error('interrupted')
    expect(Quote.new.send(:amount)).to eq(10)
    expect(Quote.private_instance_methods(false)).to include(:amount)
    expect(Quote.private_instance_methods(false)).not_to include(:discount)
    @registry.update([first, second])
    expect(Quote.new.send(:amount)).to eq(20)
  end
end
