# frozen_string_literal: true

RSpec.describe 'Lookbook integration' do
  let(:file) { 'extras/currency.rb' }

  after do
    @app&.close
  end

  it 'leaves Lookbook in control when only the base gem is required' do
    @app = Application.new(mode: 'lookbook')
    @app.request
    @app.edit(file, from: '$', to: '£')
    edited = @app.request('wait_for_preview')
    expect(edited).to include('refreshes' => 1, 'unloads' => 1, 'patches' => [])
    expect(edited.fetch('body').fetch('currency')).to eq('£')
  end

  it "uses Lookbook's configured directories and refreshes previews only after a successful patch" do
    @app = Application.new(mode: 'lookbook_enabled')
    first = @app.request
    @app.edit(file, from: '$', to: '£')
    edited = @app.request('wait_for_preview')
    expect(edited).to include('refreshes' => 1, 'unloads' => 0, 'patches' => [['symbol']])
    expect(edited.fetch('identity')).to eq(first.fetch('identity'))
    expect(edited.fetch('body').fetch('currency')).to eq('£')

    File.write(File.join(@app.root, 'extras/currency.html.erb'), 'Amount')
    template = @app.request('wait_for_preview')
    expect(template).to include('refreshes' => 2, 'unloads' => 1, 'patches' => [])

    @app.edit(file, from: '£', to: '€')
    recovered = @app.request('wait_for_preview')
    expect(recovered).to include('refreshes' => 3, 'unloads' => 1, 'patches' => [['symbol']])
    expect(recovered.fetch('body').fetch('currency')).to eq('€')
  end
end
