# frozen_string_literal: true

require 'active_support/concern'

RSpec.describe 'Active Support concerns' do
  let(:target) { Module.new { extend ActiveSupport::Concern } }
  let(:registry) { Incrementally::Registry.new(roots: [@root]) }

  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      @file = File.join(root, 'postage.rb')
      example.run
    ensure
      Object.send(:remove_const, :Postage) if Object.const_defined?(:Postage, false)
    end
  end

  def load_concern(body)
    File.write(@file, "module Postage\n  extend ActiveSupport::Concern\n#{body}\nend\n")
    load @file
    registry.record(target: Postage, path: @file)
  end

  def edit(from, to)
    source = File.read(@file)
    raise from unless source.include?(from)

    File.write(@file, source.sub(from) { to })
    registry.update([@file])
  end

  def parse(code)
    Incrementally::Source.new("module Postage; #{code}; end", target: target)
  end

  it 'updates all existing hosts without including or prepending the concern again' do
    load_concern('def fee = super + 10')
    base = Class.new { def fee = 1 }
    included = Class.new(base) { include Postage }.new
    prepended = Class.new(base) { prepend Postage }.new
    edit('10', '20')

    expect([included.fee, prepended.fee]).to eq([21, 21])
  end

  it 'distinguishes instance methods from a class_methods block and preserves lexical nesting' do
    load_concern(<<~CODE)
      def fee = 10

      class_methods do
        def fee = [amount, Module.nesting]
        private
        def amount = 1
      end
    CODE
    host = Class.new { include Postage }
    edit('10', '20')
    edit('amount = 1', 'amount = 2')
    edit('[amount,', '[amount + 1,')

    expect([host.new.fee, host.fee, host.respond_to?(:amount)]).to eq([20, [3, [Postage]], false])
  end

  it 'patches module ClassMethods in its own lexical scope' do
    load_concern('module ClassMethods; def fee = [10, Module.nesting]; end')
    host = Class.new { include Postage }
    edit('10', '20')

    expect(host.fee).to eq([20, [Postage::ClassMethods, Postage]])
  end

  it 'adds a class method without running class_methods again' do
    load_concern('class_methods do; def fee = 10; end')
    host = Class.new { include Postage }
    edit('fee = 10', 'fee = total; def total = 12')

    expect(host.fee).to eq(12)
  end

  it 'recognizes a fully qualified concern with parentheses' do
    expect(parse('extend(::ActiveSupport::Concern); def fee = 1').definitions.keys).to eq([[false, :fee]])
  end

  it 'reloads when a host already ran the edited class method' do
    load_concern('class_methods do; def configure = before_action(:verify); end')
    path = File.join(File.dirname(@file), 'host.rb')
    File.write(path, 'class PostageHost; def self.before_action(*) = nil; include Postage; configure; end')
    load(path)
    registry.record(target: PostageHost, path: path)

    expect { edit('before_action(:verify)', 'nil') }.to raise_error(Incrementally::Unsupported, /configure/)
  ensure
    Object.send(:remove_const, :PostageHost) if Object.const_defined?(:PostageHost, false)
  end

  it 'restores class methods and removes additions when a later patch fails' do
    load_concern('class_methods do; def fee = 10; end; def tax = 1')
    host = Class.new { include Postage }
    failure = TracePoint.new(:call) do |event|
      if event.defined_class == Incrementally::Patch && event.method_id == :apply && event.self.name == :tax
        raise 'interrupted'
      end
    end

    expect do
      failure.enable { edit('10; end; def tax = 1', '20; def total = 22; end; def tax = 2') }
    end.to raise_error('interrupted')
    expect(host.fee).to eq(10)
    expect(host).not_to respond_to(:total)
    expect(host.new.tax).to eq(1)
  end

  it 'reloads if a class method could retain a memoized value' do
    load_concern('class_methods do; def fee = @fee ||= 10; end')

    expect { edit('10', '20') }.to raise_error(Incrementally::ClassState)
  end

  it 'rejects an overridden class_methods macro' do
    load_concern('class_methods do; def fee = 10; end')
    Postage.define_singleton_method(:class_methods) { raise 'unexpected execution' }
    expect { edit('10', '20') }.to raise_error(Incrementally::Unsupported)
  end

  it 'rejects a changed constant in a concern' do
    load_concern('FEE = 10; def fee = FEE')
    expect { edit('10', '20') }.to raise_error(Incrementally::Unsupported, /definition of FEE/)
  end

  [
    'extend Other::Concern', 'extend something::Concern', 'extend ActiveSupport::Concern, Other',
    'extend ActiveSupport::Concern do; end', 'extend ActiveSupport::Concern; include Other',
    'extend ActiveSupport::Concern; included { alias_method :old, :fee }',
    'extend ActiveSupport::Concern; prepended { save(method(:fee)) }',
    'extend ActiveSupport::Concern; def self.included(base) = nil',
    'extend ActiveSupport::Concern; class_methods(&setup)',
    'extend ActiveSupport::Concern; class_methods { |host| def fee = 1 }',
    'extend ActiveSupport::Concern; class_methods { alias_method :new, :old }',
    'extend ActiveSupport::Concern; class_methods { def self.fee = 1 }',
    'extend ActiveSupport::Concern; class_methods { def setup = self.define_method(:fee) { 10 } }',
    'extend ActiveSupport::Concern; module Other; def fee = 1; end'
  ].each do |body|
    it "patches next to #{body} until it changes" do
      target.const_set(:ClassMethods, Module.new)
      before = parse(body)
      expect(parse("#{body}; def tax = 2").changes_from(before).map(&:name)).to eq([:tax])
      expect { parse('def other = 1').changes_from(before) }.to raise_error(Incrementally::Unsupported)
    end
  end
end
