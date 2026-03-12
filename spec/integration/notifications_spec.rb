# frozen_string_literal: true

RSpec.describe 'Development notifications' do
  let(:label) { 'app/models/catalog/label.rb' }
  let(:currency) { 'extras/currency.rb' }

  after do
    @app&.close
  end

  it 'logs a batch once with its actual targets, relative paths and patch time' do
    @app = Application.new(mode: 'incremental')
    expect(@app.request.fetch('logs')).to be_empty
    @app.edit(label, from: 'retail', to: 'trade')
    @app.edit(currency, from: '$', to: '£')

    result = @app.request
    expect(result.fetch('logs').size).to eq(1)
    line = result.fetch('logs').first
    expect(line).to include('[Incrementally] Patched', "Catalog::Label.kind (#{label})", "Currency#symbol (#{currency})")
    expect(line).to match(/in \d+\.\d{2}ms/)
    expect(line).not_to include(@app.root)

    event = result.fetch('notifications').first
    expect(event.fetch('duration_ms')).to be > 0
    expect(event.fetch('methods')).to contain_exactly('kind', 'symbol')
    expect(event.fetch('paths')).to contain_exactly(File.join(@app.root, label), File.join(@app.root, currency))
    expect(@app.request.fetch('logs')).to be_empty

    @app.edit(currency, from: '£', to: '£')
    expect(@app.request).to include('logs' => [], 'notifications' => [])
  end

  it 'logs one fallback with the reason and filename, and no patch' do
    @app = Application.new(mode: 'incremental')
    @app.request
    @app.edit(label, from: 'class Label', to: 'class Label < Object')
    result = @app.request

    expect(result.fetch('patches')).to be_empty
    path = File.join(@app.root, label)
    expect(result.fetch('notifications')).to eq([{
      'paths' => [path], 'reason' => 'unsupported_edit',
      'path' => path, 'line' => 4, 'detail' => 'The superclass changed'
    }])
    expect(result.fetch('logs')).to contain_exactly(include("Full Rails reload (unsupported edit) #{label}:4 — The superclass changed"))
  end

  it 'keeps both notifications available when the built-in subscriber is disabled' do
    @app = Application.new(mode: 'silent')
    @app.request
    @app.edit(currency, from: '$', to: '€')
    expect(@app.request).to include('patches' => [['symbol']], 'logs' => [])

    @app.edit(label, from: 'class Label', to: 'class Label < Object')
    fallback = @app.request
    expect(fallback.fetch('logs')).to be_empty
    expect(fallback.fetch('notifications').first).to include(
      'reason' => 'unsupported_edit', 'line' => 4, 'detail' => 'The superclass changed'
    )
  end
end
