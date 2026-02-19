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
    expect(result).to include('prepares' => 0, 'unloads' => 0)
    expect(@app.request('probe')).to include('updated' => [false, false], 'changes' => {})
  end
end
