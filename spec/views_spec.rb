# frozen_string_literal: true

require 'action_view'
require 'action_view/cache_expiry'

RSpec.describe Incrementally::Views do
  let(:reloader) { ActionView::CacheExpiry::ViewReloader.new(watcher: ActiveSupport::FileUpdateChecker) }

  after { Object.send(:remove_const, :ViewComponent) if Object.const_defined?(:ViewComponent, false) }

  def with_component(path)
    ActionView::PathRegistry.cast_file_system_resolvers(['/app/views'])
    base = Class.new
    base.define_singleton_method(:descendants) { [Struct.new(:identifier).new(path)] }
    Object.const_set(:ViewComponent, Module.new).const_set(:Base, base)
  end

  it "accepts only Rails' own view reloader" do
    expect(described_class.refreshable?(reloader)).to be(true)
    expect(described_class.refreshable?(Class.new(ActionView::CacheExpiry::ViewReloader).allocate)).to be(false)
    expect(described_class.refreshable?(Object.new)).to be(false)
  end

  it 'reloads when a component can compile a template from a view directory' do
    with_component('/app/views/price_component.rb')
    expect(described_class.refreshable?(reloader)).to be(false)
  end

  it 'keeps classes loaded when components live somewhere else' do
    with_component('/app/components/price_component.rb')
    expect(described_class.refreshable?(reloader)).to be(true)
  end
end
