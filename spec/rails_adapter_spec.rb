# frozen_string_literal: true

RSpec.describe Incrementally::RailsAdapter do
  let(:original) { ActiveSupport::FileUpdateChecker }
  let(:config) { ActiveSupport::OrderedOptions.new }
  let(:app) { ActiveSupport::OrderedOptions.new }
  let(:registry) { Incrementally::Registry.new(roots: []) }
  let(:adapter) { described_class.new(app: app, registry: registry, finisher: __FILE__) }

  before do
    app.config = config
    config.file_watcher = original
    app.reloader = ActiveSupport::OrderedOptions.new
    app.reloader.check = -> { false }
    config.file_watcher = adapter
  end

  it 'delegates a watcher with identical paths when the callback comes from another initializer' do
    unrelated = described_class.new(app: app, registry: registry, finisher: 'finisher.rb')
    config.file_watcher = unrelated
    watcher = unrelated.new([], {}) { :other }
    expect(watcher).to be_an_instance_of(original)
    expect(watcher.execute).to eq(:other)
    expect(config.file_watcher).to equal(unrelated)
  end

  it 'preserves a custom reload check and gives Rails its ordinary watcher' do
    custom = Object.new
    app.reloader.check = custom

    watcher = adapter.new([], {}) { :rails }
    expect(watcher).to be_an_instance_of(original)
    expect(watcher.execute).to eq(:rails)
    expect(config.file_watcher).to equal(original)
    expect(app.reloader.check).to equal(custom)
  end

  it 'leaves a replacement file watcher alone when another initializer retained the adapter' do
    replacement = Class.new(original)
    config.file_watcher = replacement
    expect(adapter.new([], {}) { :rails }).to be_an_instance_of(original)
    expect(config.file_watcher).to equal(replacement)
  end
end
