# frozen_string_literal: true

RSpec.describe 'Requests that arrive during a reload' do
  let(:currency) { 'extras/currency.rb' }
  let(:app) { Application.new(mode: 'incremental') }

  after { app.close }

  it 'reloads once and gives every request the new code' do
    app.request
    app.edit(currency, from: 'class Currency', to: "class Currency\n  CODE = 'USD'")
    app.edit(currency, from: "'$'", to: "'EUR'")
    result = app.request('together')

    expect(result).to include('bodies' => ['EUR'] * 4, 'unloads' => 1)
    expect(app.request).to include('unloads' => 1, 'notifications' => [])
  end

  it 'does not reload for a request that arrives while the first one is still running' do
    app.request
    app.edit(currency, from: 'class Currency', to: "class Currency\n  CODE = 'USD'")

    expect(app.request('inside')).to include('unloads' => 1, 'bodies' => ['$'])
  end

  it 'patches once when several requests see the same edit' do
    app.request
    app.edit(currency, from: "'$'", to: "'EUR'")
    result = app.request('together')

    expect(result).to include('bodies' => ['EUR'] * 4, 'unloads' => 0, 'patches' => [['symbol']])
  end

  it 'still reloads when asked to directly' do
    app.request
    expect(app.request('reload!')).to include('unloads' => 1)
  end
end
