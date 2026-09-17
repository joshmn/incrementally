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

  def browser(path = '/label', method: 'GET', **headers)
    options = { 'REMOTE_ADDR' => '127.0.0.1' }.merge(headers)
    app.request("browser #{JSON.generate([method, path, options])}")
  end

  after do
    app.close
  end

  it 'leaves local pages alone unless enabled' do
    expect(browser('/page').fetch('body')).not_to include('<script')
  end

  context 'with the shortcut enabled' do
    let(:mode) { 'shortcut' }
    let(:endpoint) { '/__incrementally__/reload' }
    let(:headers) { { 'HTTP_ORIGIN' => 'http://example.org', 'HTTP_X_INCREMENTALLY' => 'reload' } }

    it 'adds the shortcut to local HTML and leaves hard refresh and JSON alone' do
      page = browser('/page', 'HTTP_CACHE_CONTROL' => 'no-cache', 'HTTP_SEC_FETCH_MODE' => 'navigate',
                              'HTTP_SEC_FETCH_SITE' => 'none', 'HTTP_SEC_FETCH_DEST' => 'document')
      expect(page).to include('status' => 200, 'unloads' => 0, 'notifications' => [])
      expect(page.fetch('body')).to include('data-key="Period"', 'keydown', '</script></body>')
      expect(browser('/page', 'REMOTE_ADDR' => '192.0.2.3').fetch('body')).not_to include('<script')
      expect(browser.fetch('body')).to include('currency' => '$')
    end

    it 'queues a single full reload and resumes patching after the next page load' do
      browser('/page')
      app.edit(file, from: '$', to: 'CAD')
      expect(browser(endpoint, method: 'POST', **headers)).to include('status' => 204, 'unloads' => 0, 'patches' => [])
      expect(File.file?(marker('once'))).to be(true)
      result = browser
      expect(result).to include('unloads' => 1, 'patches' => [], 'body' => include('currency' => 'CAD'))
      expect(result.fetch('logs')).to contain_exactly(include('Full Rails reload (manual reload)'))
      expect(File.exist?(marker('once'))).to be(false)
      app.edit(file, from: 'CAD', to: 'USD')
      expect(browser).to include('unloads' => 1, 'patches' => [['symbol']])
    end

    it 'rejects remote requests, cross-origin requests and ordinary form submissions' do
      [headers.merge('REMOTE_ADDR' => '192.0.2.3'), headers.merge('HTTP_ORIGIN' => 'https://example.net'),
       headers.except('HTTP_X_INCREMENTALLY'), headers.except('HTTP_ORIGIN')].each do |options|
        expect(browser(endpoint, method: 'POST', **options)).to include('status' => 403)
        expect(File.exist?(marker('once'))).to be(false)
      end
    end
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
