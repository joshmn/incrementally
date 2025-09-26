# frozen_string_literal: true

RSpec.describe 'Reloading a Rails application' do
  let(:label) { 'app/models/catalog/label.rb' }
  let(:currency) { 'extras/currency.rb' }
  let(:reference) { Application.new(mode: 'rails') }
  let(:experimental) { Application.new(mode: 'incremental') }
  let(:apps) { [reference, experimental] }

  around do |example|
    example.run
  ensure
    apps.each(&:close)
  end

  before do
    @previous = compare
  end

  def edit(file, from:, to:)
    apps.each { |app| app.edit(file, from: from, to: to) }
  end

  def compare(route = '/label')
    baseline, candidate = apps.map { |app| app.request(route) }
    expect(baseline).to include('status' => 200)
    expect(candidate).to include(baseline.slice('status', 'body'))
    candidate
  end

  def verify_patch(*methods)
    current = compare
    expect(current.fetch('patches').flatten).to match_array(methods)
    expect(current.slice('identity', 'unloads')).to eq(@previous.slice('identity', 'unloads'))
    @previous = current
  end

  def verify_reload(route = '/label')
    current = compare(route)
    expect(current.fetch('patches')).to be_empty
    expect(current.fetch('identity')).not_to eq(@previous.fetch('identity'))
    expect(current.fetch('unloads')).to be > @previous.fetch('unloads')
    @previous = current
  end

  it 'patches methods under app/models and a custom autoload root with default settings' do
    edit(label, from: '10 USD', to: '20 EUR')
    edit(label, from: 'retail', to: 'trade')
    edit(currency, from: '$', to: '€')
    verify_patch('price', 'kind', 'symbol')

    expect(@previous['body']).to include(
      'text' => 'Item Tea 20 EUR',
      'currency' => '€',
      'kind' => 'trade',
      'private' => true,
      'frozen' => true
    )

    verify_patch
  end
end
