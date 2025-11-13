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

  context 'when a class method caches its result' do
    let(:apps) do
      %w[rails incremental].map do |mode|
        Application.new(mode: mode) do |root|
          File.write(File.join(root, currency), <<~RUBY)
            class Currency
              def self.symbol
                @symbol ||= 'USD'
              end

              def self.code
                'CAD'
              end

              def symbol
                self.class.symbol
              end
            end
          RUBY
        end
      end
    end

    it 'reloads the class and returns the new value on the first request' do
      expect(@previous.fetch('body')).to include('currency' => 'USD')
      edit(currency, from: 'USD', to: 'EURO')
      verify_reload
      expect(@previous.fetch('body')).to include('currency' => 'EURO')
      expect(@previous.fetch('logs')).to contain_exactly(include("Full Rails reload (class state) #{currency}"))
      verify_patch
    end

    it 'reloads the entire batch when a helper behind the cache changes' do
      edit(currency, from: "'USD'", to: 'code')
      verify_reload
      expect(@previous.fetch('body')).to include('currency' => 'CAD')

      edit(currency, from: 'CAD', to: 'EURO')
      edit(label, from: 'retail', to: 'trade')
      verify_reload
      expect(@previous.fetch('body')).to include('currency' => 'EURO', 'kind' => 'trade')

      edit(label, from: 'trade', to: 'retail')
      verify_patch('kind')
    end
  end

  context 'when the controller has already served a request' do
    let(:apps) do
      %w[rails incremental].map do |mode|
        Application.new(mode: mode) do |root|
          directory = File.join(root, 'app/controllers')
          File.write(File.join(directory, 'parent_controller.rb'), "class ParentController < ActionController::API\nend\n")
          child = File.join(directory, 'labels_controller.rb')
          File.write(child, File.read(child).sub('ActionController::API', 'ParentController'))
          routes = File.join(root, 'config/routes.rb')
          extra = "  get '/extra', to: 'labels#extra'"
          File.write(routes, File.read(routes).sub("  get '/label'", "#{extra}\n  get '/label'"))
        end
      end
    end

    it 'makes an action added to the parent available on the child without unloading it' do
      action = "  def extra\n    render json: { code: 'USD' }\n  end\nend"
      edit('app/controllers/parent_controller.rb', from: 'end', to: action)
      response = compare('/extra')
      expect(response).to include('body' => { 'code' => 'USD' }, 'patches' => [['extra']], 'unloads' => 0)
      expect(compare('/extra')).to include('patches' => [], 'unloads' => 0)
    end
  end

  it 'updates callers, required arguments, new private helpers and class methods in one batch' do
    edit(label, from: 'def price', to: 'def price(amount, currency:)')
    edit(label, from: "'10 USD'", to: '"#{amount} #{currency}"')
    edit(label, from: '#{price}', to: '#{price(amount, currency: self.class.unit)}')
    edit(label, from: '    private', to: "    def self.unit = 'CAD'\n\n    private\n\n    def amount = 15")

    verify_patch('call', 'unit', 'amount', 'price')
    expect(@previous.fetch('body')).to include('text' => 'Item Tea 15 CAD', 'private' => true)
  end

  it 'preserves lexical lookup across edits, reverts, and a structural change' do
    edit(label, from: '#{PREFIX}', to: '#{PREFIX.upcase}')
    verify_patch('call')

    edit(label, from: '#{PREFIX.upcase}', to: '#{PREFIX}')
    verify_patch('call')

    edit(label, from: 'def call', to: "def unit = 1\n    def call")
    verify_patch('unit', 'call', 'kind', 'price')

    edit(label, from: '10 USD', to: '11 USD')
    verify_patch('price')

    edit(label, from: "def unit = 1\n    ", to: '')
    verify_reload
  end

  it 'hands a mixed batch with a model validation to Rails' do
    edit(label, from: '10 USD', to: '20 USD')
    edit('app/models/product.rb', from: 'presence: true', to: 'length: { minimum: 4 }')
    verify_reload
    expect(@previous['body'].fetch('valid')).to be(false)

    edit(label, from: '20 USD', to: '22 USD')
    verify_patch('price')
  end

  it 'does not suppress route updates when a method also changes' do
    edit(label, from: '10 USD', to: '20 USD')
    edit('config/routes.rb', from: '/label', to: '/tag')
    verify_reload('/tag')
  end
end
