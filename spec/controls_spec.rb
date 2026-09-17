# frozen_string_literal: true

RSpec.describe Incrementally::Controls do
  it 'keeps a newer request submitted during a reload' do
    Dir.mktmpdir do |root|
      controls = described_class.new(root)
      controls.request
      expect(controls.reason(false)).to eq(:manual_reload)
      path = File.join(root, 'tmp/incrementally/once')
      FileUtils.touch(path, mtime: File.mtime(path) + 1)
      controls.complete
      expect(controls.reason(false)).to eq(:manual_reload)
      controls.complete
      expect(controls.reason(false)).to be_nil
    end
  end

  it 'honors a switch left in place across a restart without reloading on idle requests' do
    Dir.mktmpdir do |root|
      described_class.new(root).toggle
      controls = described_class.new(root)
      expect(controls.reason(false)).to be_nil
      expect(controls.reason(true)).to eq(:disabled)
      expect(controls.reason(false)).to be_nil
    end
  end
end
