# frozen_string_literal: true

RSpec.describe Incrementally::FileEvents do
  let(:root) { File.realpath(Dir.mktmpdir) }
  let(:extras) { File.join(root, 'extras') }
  let(:first) { File.join(extras, 'a.rb') }
  let(:second) { File.join(extras, 'nested/b.rb') }
  let(:explicit) { File.join(extras, 'explicit.yml') }
  let(:events) { described_class.new([explicit], { extras => [:rb] }) }

  after do
    events.finalizer.call
    FileUtils.remove_entry(root)
  end

  it 'filters by Rails watch rules and combines repeat saves across callbacks' do
    events.changed([File.join(root, 'outside.rb')], [File.join(extras, 'a.js')], [])
    expect(events.updated?).to be(false)
    events.changed([first, explicit], [], [])
    events.changed([second, first], [], [])
    expect(events.updated?).to be(true)
    expect(events.drain.keys).to contain_exactly(first, second, explicit)
    expect(events.updated?).to be(false)
  end

  it 'keeps changes arriving while the previous batch is being applied' do
    events.changed([first], [], [])
    batch = events.drain
    events.changed([first, second], [], [])
    expect(batch).to eq(first => :modified)
    expect(events.drain.keys).to contain_exactly(first, second)
  end

  it 'remembers which files were added and removed across callbacks' do
    events.changed([], [first], [second])
    events.changed([first, second], [], [])
    expect(events.drain).to eq(first => :added, second => :removed)
    expect(events.updated?).to be(false)
  end

  it 'recognizes an editor replacing a file at the same path' do
    events.changed([], [], [first])
    events.changed([], [first], [])
    expect(events.drain).to eq(first => :added)
  end

  it 'restarts the quiet period on each save and drains the batch once' do
    clock = Class.new(described_class) { attr_accessor :now }
    watcher = clock.new([], { extras => [:rb] }, debounce: 0.02)
    watcher.now = 0.0
    watcher.changed([first], [], [])
    watcher.now = 0.015
    watcher.changed([first, second], [], [])
    watcher.now = 0.025
    expect(watcher.updated?).to be(false)
    expect(watcher.drain).to be_empty

    watcher.now = 0.036
    expect(watcher.updated?).to be(true)
    expect(watcher.drain.keys).to contain_exactly(first, second)
    expect(watcher.updated?).to be(false)
  ensure
    watcher&.finalizer&.call
  end

  it 'rejects invalid timing settings' do
    expect { described_class.new([], {}, latency: -1) }.to raise_error(ArgumentError, /latency/)
    expect { described_class.new([], {}, debounce: Float::NAN) }.to raise_error(ArgumentError, /debounce/)
  end

  it 'debounces eager reloads and uses one worker for saves during a reload' do
    watcher = described_class.new([], { extras => [:rb] }, debounce: 0.03)
    batches = Queue.new
    resume = Queue.new
    watcher.eager_reload = lambda do
      batches << [Thread.current, watcher.drain]
      resume.pop
    end

    watcher.changed([first], [], [])
    watcher.changed([first, second], [], [])
    worker, batch = batches.pop(timeout: 2)
    expect(batch).to eq(first => :modified, second => :modified)
    watcher.changed([second], [], [])
    resume << true
    expect(batches.pop(timeout: 2)).to eq([worker, { second => :modified }])
    resume << true
    expect(worker.join(2)).to equal(worker)
  ensure
    resume&.close
    watcher&.finalizer&.call
  end

  it 'cancels an outstanding debounce when the listener stops' do
    watcher = described_class.new([], { extras => [:rb] }, debounce: 60)
    watcher.eager_reload = -> { raise 'unexpected reload' }
    watcher.changed([first], [], [])
    worker = watcher.instance_variable_get(:@worker)
    watcher.stop
    expect(worker.join(2)).to equal(worker)
  ensure
    watcher&.finalizer&.call
  end

  it 'keeps a reported batch ready when the caller arrives before Rails drains it' do
    clock = Class.new(described_class) { attr_accessor :now }
    watcher = clock.new([], { extras => [:rb] }, debounce: 0.01)
    watcher.now = 0.0
    watcher.changed([], [second], [])
    watcher.now = 0.012
    expect(watcher.updated?).to be(true)
    watcher.changed([first], [], [])
    expect(watcher.updated?).to be(true)
    expect(watcher.drain).to eq(second => :added, first => :modified)

    watcher.changed([first], [], [])
    expect(watcher.updated?).to be(false)
    watcher.now = 0.025
    expect(watcher.drain).to eq(first => :modified)
  ensure
    watcher&.finalizer&.call
  end

  it 'restarts the listener and requests a full reload when a watched directory appears' do
    expect(events.updated?).to be(false)
    Dir.mkdir(extras)
    expect(events.updated?).to be(true)
    expect(events.drain).to be_nil
  end
end
