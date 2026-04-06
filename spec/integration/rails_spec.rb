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

  it 'matches Rails when adding, editing and removing a heredoc in a private method' do
    edit(label, from: "'10 USD'", to: "<<~TEXT.strip\n        10 USD\n      TEXT")
    verify_patch('price')
    edit(label, from: '10 USD', to: '20 EUR')
    verify_patch('price')
    expect(@previous['body']['text']).to eq('Item Tea 20 EUR')

    edit(label, from: 'retail', to: 'trade')
    verify_patch('kind')
    edit(label, from: "<<~TEXT.strip\n        20 EUR\n      TEXT", to: "'30 CAD'")
    verify_patch('price')
  end

  context 'with an Active Support concern' do
    let(:formatting) { 'extras/currency_formatting.rb' }

    let(:apps) do
      %w[rails incremental].map do |mode|
        Application.new(mode: mode) do |root|
          File.write(File.join(root, currency), "class Currency\n  include CurrencyFormatting\nend\n")
          File.write(File.join(root, formatting), <<~RUBY)
            module CurrencyFormatting
              extend ActiveSupport::Concern

              class_methods do
                def code = 'USD'
              end

              def symbol = self.class.code
            end
          RUBY
        end
      end
    end

    it 'updates the existing host until the concern needs to run setup again' do
      edit(formatting, from: 'USD', to: 'CAD')
      verify_patch('code')
      expect(@previous['body']['currency']).to eq('CAD')
      expect(@previous['notifications'].first.fetch('changes').values.flatten).to eq(['CurrencyFormatting::ClassMethods#code'])

      edit(formatting, from: 'def symbol = self.class.code', to: "def symbol = pretty\n  private\n  def pretty = self.class.code.downcase")
      verify_patch('symbol', 'pretty')
      expect(@previous['body']['currency']).to eq('cad')

      edit(formatting, from: 'def symbol = pretty', to: 'included { alias_method :symbol, :pretty; public :symbol }')
      verify_reload
      edit(formatting, from: 'downcase', to: 'upcase')
      verify_reload
      expect(@previous['body']['currency']).to eq('CAD')
    end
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
          File.write(File.join(directory, 'extra_actions.rb'), "module ExtraActions\n  extend ActiveSupport::Concern\nend\n")
          child = File.join(directory, 'labels_controller.rb')
          File.write(child, File.read(child).sub('ActionController::API', "ParentController\n  include ExtraActions"))
          routes = File.join(root, 'config/routes.rb')
          extra = "  get '/extra', to: 'labels#extra'"
          File.write(routes, File.read(routes).sub("  get '/label'", "#{extra}\n  get '/label'"))
        end
      end
    end

    it 'makes a new action in a concern available on an existing controller' do
      action = "  def extra\n    render json: { code: 'CAD' }\n  end\nend"
      edit('app/controllers/extra_actions.rb', from: "\nend", to: "\n#{action}")
      expect(compare('/extra')).to include('body' => { 'code' => 'CAD' }, 'patches' => [['extra']], 'unloads' => 0)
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

  it 'registers, loads, edits and unloads a new class with Zeitwerk' do
    file = 'extras/exchange.rb'
    apps.each do |app|
      File.write(File.join(app.root, file), "class Exchange; def self.symbol = 'EUR'; end")
    end

    edit(currency, from: "'$'", to: 'Exchange.symbol')
    verify_patch('symbol')
    expect(@previous.fetch('body').fetch('currency')).to eq('EUR')
    expect(@previous.fetch('notifications').first.fetch('autoloads').values).to eq(['Exchange'])

    edit(file, from: 'EUR', to: 'USD')
    verify_patch('symbol')
    expect(@previous.fetch('body').fetch('currency')).to eq('USD')

    edit(currency, from: 'Exchange.symbol', to: "defined?(Exchange) || 'gone'")
    apps.each { |app| File.delete(File.join(app.root, file)) }
    verify_reload
    expect(@previous.fetch('body').fetch('currency')).to eq('gone')
  end

  it 'supports new classes in loaded namespaces and checks the expected constant' do
    apps.each do |app|
      File.write(File.join(app.root, 'app/models/catalog/unit.rb'), "class Catalog::Unit; def self.name_for_price = 'JPY'; end")
    end
    edit(currency, from: "'$'", to: 'Catalog::Unit.name_for_price')
    verify_patch('symbol')
    expect(@previous.fetch('body').fetch('currency')).to eq('JPY')

    apps.each { |app| File.write(File.join(app.root, 'extras/missing.rb'), 'class Incorrect; end') }
    verify_reload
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

  it 'handles file creation, rename and deletion' do
    apps.each { |app| File.write(File.join(app.root, 'extras/extra.rb'), 'class Extra; end') }
    verify_patch
    expect(@previous.fetch('notifications').first.fetch('autoloads').values).to eq(['Extra'])

    apps.each do |app|
      File.rename(File.join(app.root, 'extras/extra.rb'), File.join(app.root, 'extras/moved.rb'))
      File.write(File.join(app.root, 'extras/moved.rb'), 'class Moved; end')
    end
    verify_reload
    apps.each { |app| File.delete(File.join(app.root, 'extras/moved.rb')) }
    verify_reload
  end

  it 'recovers from a syntax error, then resumes patching' do
    edit(label, from: 'def price', to: 'def price(')
    errors = apps.map(&:request)
    expect(errors.first.fetch('message')).to match(/syntax error/i)
    expect(errors.last.fetch('error')).to eq(errors.first.fetch('error'))
    expect(errors.last.fetch('message')).to match(/syntax error/i)

    edit(label, from: 'def price(', to: 'def price')
    verify_reload

    edit(label, from: '10 USD', to: '12 USD')
    verify_patch('price')
  end

  it 'waits for an active reader before replacing two methods' do
    edit(label, from: 'retail', to: 'trade')
    edit(currency, from: '$', to: '€')
    baseline, candidate = apps.map { |app| app.request('overlap') }
    expect(candidate).to include('reader' => [['retail', '$'], ['retail', '$']])
    expect(candidate.fetch('writer')).to include('kind' => 'trade', 'currency' => '€')
    expect(candidate.slice('reader', 'writer')).to eq(baseline.slice('reader', 'writer'))
    expect(candidate.fetch('patches').flatten).to match_array(%w[kind symbol])
  end

  it 'matches Rails through a repeatable sequence of edits' do
    random = Random.new(84921)
    previous = '10 USD'
    25.times do
      price = "#{random.rand(100..999)} USD"
      edit(label, from: previous, to: price)
      verify_patch(*(price == previous ? [] : ['price']))
      expect(@previous['body']['text']).to end_with(price)
      previous = price
    end
  end
end
