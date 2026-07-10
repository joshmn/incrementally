# frozen_string_literal: true

require 'action_cable'
require 'active_record'
require 'active_support/subscriber'

RSpec.describe 'Methods Rails caches' do
  around do |example|
    Dir.mktmpdir do |root|
      @file = File.join(root, 'shipping.rb')
      @registry = Incrementally::Registry.new(roots: [root])
      example.run
    ensure
      Object.send(:remove_const, :Shipping) if Object.const_defined?(:Shipping, false)
    end
  end

  def register(code)
    File.write(@file, code)
    load @file
    @registry.record(target: Shipping, path: @file)
  end

  def edit(from, to)
    source = File.read(@file)
    raise from unless source.include?(from)

    File.write(@file, source.sub(from) { to })
    @registry.update([@file])
  end

  %i[table_name table_name_prefix table_name_suffix inheritance_column model_name].each do |method|
    it "reloads when a helper behind #{method} changes" do
      register("class Shipping < ActiveRecord::Base; def self.#{method} = source; def self.source = 'old'; end")
      expect { edit('old', 'new') }.to raise_error(Incrementally::Unsupported, /#{method}/)
      expect(Shipping.source).to eq('old')
    end
  end

  it 'reloads for a namespace that supplies a table prefix' do
    register("module Shipping; def self.table_name_prefix = 'old_'; end")
    expect { edit('old_', 'new_') }.to raise_error(Incrementally::Unsupported, /table_name_prefix/)
  end

  it 'reloads for a new default scope override' do
    register('class Shipping < ActiveRecord::Base; end')
    expect { edit('; end', '; def self.default_scope = none; end') }.to raise_error(Incrementally::Unsupported, /default_scope/)
  end

  it 'can still replace an existing default scope override' do
    register('class Shipping < ActiveRecord::Base; def self.default_scope = all; end')
    expect(edit('= all', '= none')).to eq([:default_scope])
  end

  it 'reloads when an attribute type gains a serializer after a cast' do
    register('class Shipping < ActiveModel::Type::Integer; end')
    Shipping.new.cast(10)
    expect { edit('; end', '; def serialize(value) = value + 1; end') }.to raise_error(Incrementally::Unsupported, /serialize/)
  end

  it 'allows ordinary serializers and instance methods with similar names' do
    register('class Shipping; def table_name = 1; end')
    expect(edit('1', '2; def serialize = table_name')).to eq(%i[table_name serialize])
  end

  it 'leaves unrelated classes free to use the same class method names' do
    register('class Shipping; def self.table_name = 1; end')
    expect(edit('1', '2; def self.default_scope = 3')).to eq(%i[table_name default_scope])
  end

  it 'handles a new public action on a module used by a channel' do
    register('module Shipping; extend ActiveSupport::Concern; def ping = 1; end')
    channel = Class.new(ActionCable::Channel::Base) { include Shipping }
    expect(channel.action_methods).not_to include('pong')

    expect(edit('1', '2; def pong = 3')).to eq(%i[ping pong])
    expect(channel.action_methods).to include('pong')
  end

  it 'reloads before adding a handler to an attached subscriber through a module' do
    register('module Shipping; def opened(event) = 1; end')
    subscriber = Class.new(ActiveSupport::Subscriber) { include Shipping }
    subscriber.attach_to(:shipping, inherit_all: true)

    expect { edit('1', '2; def closed(event) = 3') }.to raise_error(Incrementally::Unsupported, /subscriber/)
    expect(subscriber.new.opened(nil)).to eq(1)
  ensure
    subscriber&.detach_from(:shipping)
  end

  it 'refreshes a channel again if a later edit in the batch fails' do
    register('module Shipping; def ping = 1; end')
    channel = Class.new(ActionCable::Channel::Base) { include Shipping }
    failure = TracePoint.new(:call) do |event|
      next unless event.defined_class == Incrementally::Patch && event.method_id == :apply && event.self.name == :last

      expect(channel.action_methods).to include('pong')
      raise 'interrupted'
    end

    expect { failure.enable { edit('1', '2; def pong = 3; def last = 4') } }.to raise_error('interrupted')
    expect(channel.action_methods).not_to include('pong')
    expect(channel.public_instance_methods).not_to include(:pong)
  end
end
