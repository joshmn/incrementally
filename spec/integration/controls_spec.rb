# frozen_string_literal: true

RSpec.describe 'Development reload controls' do
  let(:file) { 'extras/currency.rb' }
  let(:mode) { 'incremental' }
  let(:app) { Application.new(mode: mode) }

  def marker(name)
    File.join(app.root, 'tmp/incrementally', name)
  end

  def touch(name)
    FileUtils.mkdir_p(File.dirname(marker(name)))
    FileUtils.touch(marker(name))
  end

  after do
    app.close
  end

  %w[incremental evented].each do |watcher|
    context "with #{watcher} settings" do
      let(:mode) { watcher }
      let(:next_edit) { watcher == 'evented' ? 'wait_for_change' : '/label' }

      it 'reloads without an edit once, then resumes patching' do
        original = app.request
        touch('once')
        result = app.request
        expect(result).to include('unloads' => 1, 'prepares' => 1, 'patches' => [])
        expect(result.fetch('identity')).not_to eq(original.fetch('identity'))
        expect(result.fetch('notifications')).to contain_exactly(include('reason' => 'manual_reload'))
        expect(File.exist?(marker('once'))).to be(false)
        expect(app.request).to include('unloads' => 1, 'prepares' => 1, 'notifications' => [])

        app.edit(file, from: '$', to: 'CAD')
        expect(app.request(next_edit)).to include('unloads' => 1, 'patches' => [['symbol']])
      end

      it 'keeps the off switch across edits and leaves idle requests alone' do
        app.request
        touch('off')
        expect(app.request).to include('unloads' => 1, 'patches' => [])
        expect(app.request).to include('unloads' => 1, 'notifications' => [])
        app.edit(file, from: '$', to: 'CAD')
        result = app.request(next_edit)
        expect(result).to include('unloads' => 2, 'patches' => [], 'body' => include('currency' => 'CAD'))
        expect(result.fetch('notifications')).to contain_exactly(include('reason' => 'disabled'))
        touch('once')
        expect(app.request).to include('unloads' => 3, 'patches' => [])
        expect(File.exist?(marker('off'))).to be(true)
        expect(File.exist?(marker('once'))).to be(false)
        File.delete(marker('off'))
        app.edit(file, from: 'CAD', to: 'USD')
        expect(app.request(next_edit)).to include('unloads' => 3, 'patches' => [['symbol']])
      end
    end
  end

  it 'keeps a pending edit out of the patch path and consumes the request after prepare succeeds' do
    app.request
    app.edit(file, from: '$', to: 'CAD')
    touch('once')
    expect(app.request('probe')).to include('notifications' => [], 'unloads' => 0)
    expect(File.exist?(marker('once'))).to be(true)
    expect(app.request).to include('unloads' => 1, 'patches' => [], 'body' => include('currency' => 'CAD'))
    expect(app.request).to include('unloads' => 1, 'patches' => [])
  end
end
