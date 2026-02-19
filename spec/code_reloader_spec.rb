# frozen_string_literal: true

RSpec.describe Incrementally::CodeReloader do
  let(:root) { File.realpath(Dir.mktmpdir) }
  let(:path) { File.join(root, 'currency.rb') }
  let(:registry) { Incrementally::Registry.new(roots: [root]) }
  let(:calls) { [] }
  let(:reloader) { described_class.new(watcher: watcher, registry: registry) { calls << :reload } }

  after do
    FileUtils.remove_entry(root)
  end

  shared_examples 'a Rails code reloader' do
    before do
      File.write(path, 'class Currency; end')
      expect(reloader.updated?).to be(false)
      File.write(path, 'class Currency; def symbol = "$"; end')
      watcher.changed([path], [], []) if watcher.partial?
    end

    it 'reports pending changes repeatedly and acknowledges them on execute' do
      2.times do
        expect(reloader.updated?).to be(true)
        expect(watcher.changes).to eq(path => :modified)
      end

      expect(calls).to be_empty
      expect(reloader.execute_if_updated { calls << :before }).to be(true)
      expect(reloader.execute_if_updated { calls << :before }).to be(false)
      expect(calls).to eq(%i[before reload])

      reloader.execute
      expect(calls).to eq(%i[before reload reload])
    end

    it 'keeps a rejected change pending until Rails executes its callback' do
      expect(reloader.updated?).to be(true)
      expect(reloader.reload_incrementally).to be(false)
      expect(reloader.updated?).to be(true)
      expect(calls).to be_empty

      reloader.execute
      expect(calls).to eq([:reload])
      expect(reloader.updated?).to be(false)
    end
  end

  context 'when polling' do
    let(:watcher) { Incrementally::WatchSet.new(files: [path], directories: {}) }

    include_examples 'a Rails code reloader'
  end

  context 'with filesystem events' do
    let(:watcher) { Incrementally::FileEvents.new([path], {}).tap(&:stop) }

    include_examples 'a Rails code reloader'
  end
end
