# frozen_string_literal: true

RSpec.describe 'Application code reloading' do
  let(:file) { 'extras/currency.rb' }

  after do
    @app.close if @app
  end

  %w[incremental evented].each do |mode|
    it "uses the configured #{mode} watcher outside the code reloader" do
      @app = Application.new(mode: mode)
      expect(@app.request('configuration')).to eq('restored' => true, 'incremental' => true, 'check' => true)
    end
  end

  %w[disabled custom always].each do |mode|
    it "leaves the #{mode} configuration and reload check to Rails" do
      @app = Application.new(mode: mode)
      expect(@app.request('configuration')).to eq('restored' => true, 'incremental' => false, 'check' => false)
      @app.request
      @app.edit(file, from: '$', to: 'CAD')
      result = @app.request
      expect(result.fetch('body')).to include('currency' => 'CAD')
      expect(result.fetch('patches')).to be_empty
    end
  end

  it 'lets anyone check for updates without changing running code or consuming the edit' do
    @app = Application.new(mode: 'incremental')
    @app.request
    @app.edit(file, from: '$', to: 'CAD')
    expect(@app.request('probe')).to eq(
      'updated' => [true, true],
      'changes' => { File.join(@app.root, file) => 'modified' },
      'currency' => '$',
      'notifications' => [],
      'unloads' => 0
    )

    @app.edit('app/models/catalog/label.rb', from: 'retail', to: 'trade')
    result = @app.request
    expect(result.fetch('body')).to include('currency' => 'CAD', 'kind' => 'trade')
    expect(result.fetch('patches').flatten).to contain_exactly('kind', 'symbol')
    expect(result).to include('prepares' => 1, 'unloads' => 0)
    expect(@app.request('probe')).to include('updated' => [false, false], 'changes' => {})
  end

  it 'patches before work wrapped by Rails outside the HTTP middleware' do
    @app = Application.new(mode: 'incremental')
    @app.request
    @app.edit(file, from: '$', to: 'CAD')
    expect(@app.request('wrap')).to eq('currency' => 'CAD', 'patches' => [['symbol']], 'prepares' => 1, 'unloads' => 0)
    expect(@app.request).to include('patches' => [], 'unloads' => 0)
  end

  it 'runs a forced reload even with a pending, patchable edit and records fresh definitions' do
    @app = Application.new(mode: 'incremental')
    original = @app.request
    @app.edit(file, from: '$', to: 'CAD')
    expect(@app.request('probe')).to include('updated' => [true, true])

    reloaded = @app.request('reload!')
    expect(reloaded).to include('unloads' => 1, 'patches' => [], 'notifications' => [])
    expect(reloaded.fetch('prepares')).to be_positive
    expect(reloaded.fetch('identity')).not_to eq(original.fetch('identity'))
    expect(reloaded.fetch('body')).to include('currency' => 'CAD')

    @app.edit(file, from: 'CAD', to: 'USD')
    expect(@app.request).to include('patches' => [['symbol']], 'unloads' => 1, 'prepares' => reloaded.fetch('prepares') + 1)
  end

  it 'lets Rails run the full lifecycle for a route change alone' do
    @app = Application.new(mode: 'incremental')
    @app.request
    @app.edit('config/routes.rb', from: '/label', to: '/new_label')
    result = @app.request('/new_label')
    expect(result).to include('status' => 200, 'patches' => [], 'notifications' => [], 'unloads' => 1, 'prepares' => 1)

    @app.edit(file, from: '$', to: 'CAD')
    expect(@app.request('/new_label')).to include('patches' => [['symbol']], 'unloads' => 1, 'prepares' => 2)
  end
end
