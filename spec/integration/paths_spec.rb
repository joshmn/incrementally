# frozen_string_literal: true

RSpec.describe 'Configuring reloadable paths' do
  it 'limits patching to configured paths and lets Rails reload other edits' do
    app = Application.new(mode: 'restricted')
    first = app.request
    app.edit('app/models/catalog/label.rb', from: '10 USD', to: '20 USD')
    edited = app.request
    expect(edited).to include('identity' => first.fetch('identity'), 'patches' => [['price']], 'unloads' => 0)
    expect(edited.fetch('body').fetch('text')).to end_with('20 USD')

    app.edit('extras/currency.rb', from: '$', to: '£')
    excluded = app.request
    expect(excluded).to include('patches' => [], 'unloads' => 1)
    expect(excluded.fetch('body').fetch('currency')).to eq('£')
  ensure
    app.close if app
  end

  it 'leaves the Rails reloader intact with no eligible directories' do
    app = Application.new(mode: 'disabled')
    first = app.request
    app.edit('extras/currency.rb', from: '$', to: '£')
    second = app.request
    expect(second['body']['currency']).to eq('£')
    expect(second['unloads']).to eq(1)
    expect(second['identity']).not_to eq(first['identity'])
    expect(second['patches']).to be_empty
  ensure
    app.close if app
  end
end
