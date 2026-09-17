# frozen_string_literal: true

RSpec.describe 'Rails prepare callbacks' do
  let(:currency) { 'extras/currency.rb' }
  let(:label) { 'app/models/catalog/label.rb' }
  let(:mode) { 'incremental' }
  let(:registry) { nil }
  let(:app) do
    Application.new(mode: mode) do |root|
      initializers = File.join(root, 'config/initializers')
      FileUtils.mkdir_p(initializers)
      File.write(File.join(initializers, 'registry.rb'), registry) if registry
      File.write(File.join(initializers, 'prices.rb'), <<~RUBY)
        Rails.application.config.to_prepare do
          currency = Currency.new.symbol
          raise 'invalid price' if currency == 'broken'

          locked = ActiveSupport::Dependencies.interlock.raw_state do |threads|
            threads.dig(Thread.current, :exclusive)
          end
          Rails.application.config.x.price = [Catalog::Label.kind, currency, locked]
        end
      RUBY

      controller = File.join(root, 'app/controllers/labels_controller.rb')
      fields = 'price: Rails.application.config.x.price,'
      fields += ' symbols: Currency::SYMBOLS, registrations: Rails.application.config.x.registrations,' if registry
      File.write(controller, File.read(controller).sub('render json: {', "render json: { #{fields}"))
    end
  end

  after do
    app.close
  end

  it 'prepares once under the unload lock after both methods have changed' do
    original = app.request
    expect(original.fetch('body').fetch('price').first(2)).to eq(['retail', '$'])
    app.edit(currency, from: '$', to: 'CAD')
    app.edit(label, from: 'retail', to: 'trade')
    result = app.request
    expect(result.fetch('body').fetch('price')).to eq(['trade', 'CAD', true])
    expect(result).to include('prepares' => 1, 'unloads' => 0, 'identity' => original.fetch('identity'))

    app.edit(currency, from: 'CAD', to: 'CAD')
    expect(app.request).to include('prepares' => 1, 'patches' => [])
    expect(app.request).to include('prepares' => 1, 'patches' => [])
  end

  it 'propagates a callback failure without retrying it in the same request' do
    app.request
    app.edit(currency, from: '$', to: 'broken')
    error = app.request
    expect(error).to include('error' => 'RuntimeError', 'message' => 'invalid price', 'unloads' => 0)

    app.edit(currency, from: 'broken', to: 'CAD')
    recovered = app.request
    expect(recovered).to include('unloads' => 1, 'patches' => [])
    expect(recovered.fetch('body').fetch('price').first(2)).to eq(['retail', 'CAD'])

    app.edit(currency, from: 'CAD', to: 'USD')
    patched = app.request
    expect(patched).to include('unloads' => 1, 'patches' => [['symbol']])
    expect(patched.fetch('body').fetch('price')).to eq(['retail', 'USD', true])
  end

  it 'leaves the callback to Rails on fallback' do
    app.request
    app.edit(currency, from: 'class Currency', to: 'class Currency < Object')
    expect(app.request).to include('prepares' => 1, 'unloads' => 1, 'patches' => [])
  end

  it 'retains a manual reload request if a prepare callback raises' do
    app.request
    once = File.join(app.root, 'tmp/incrementally/once')
    FileUtils.mkdir_p(File.dirname(once))
    FileUtils.touch(once)
    app.edit(currency, from: '$', to: 'broken')
    expect(app.request).to include('message' => 'invalid price', 'unloads' => 1)
    expect(File.exist?(once)).to be(true)

    app.edit(currency, from: 'broken', to: 'CAD')
    expect(app.request).to include('unloads' => 2, 'patches' => [])
    expect(File.exist?(once)).to be(false)
  end

  context 'with a registry that can only be populated once per class load' do
    let(:registry) do
      <<~RUBY
        Rails.application.config.incrementally.prepare_on_reload_only = ['config/initializers/registry.rb']
        Rails.application.config.x.registrations = 0

        Rails.application.config.to_prepare do
          Currency.const_set(:SYMBOLS, []) unless Currency.const_defined?(:SYMBOLS, false)
          Currency::SYMBOLS << :dollar
          Currency::SYMBOLS.freeze
        end

        Rails.application.config.to_prepare do
          Rails.application.config.x.registrations += 1
        end
      RUBY
    end

    it 'keeps the registry while running callbacks from other files and callbacks added after boot' do
      app.request
      app.edit(currency, from: '$', to: 'CAD')

      expect(app.request).to include(
        'unloads' => 0, 'prepares' => 1, 'patches' => [['symbol']],
        'body' => include('registrations' => 1, 'symbols' => ['dollar'], 'price' => ['retail', 'CAD', true])
      )
    end

    it 'rebuilds the registry on a full reload and keeps it on the next patch' do
      app.request
      app.edit(currency, from: 'class Currency', to: 'class Currency < Object')
      reloaded = app.request
      app.edit(currency, from: '$', to: 'USD')

      expect([reloaded, app.request]).to match([
        include('unloads' => 1, 'patches' => [], 'body' => include('registrations' => 2, 'symbols' => ['dollar'])),
        include('unloads' => 1, 'patches' => [['symbol']], 'body' => include('registrations' => 2, 'currency' => 'USD'))
      ])
    end

    it 'still reports exceptions from other callbacks' do
      app.request
      app.edit(currency, from: '$', to: 'broken')
      expect(app.request).to include('error' => 'RuntimeError', 'message' => 'invalid price', 'unloads' => 0)
    end
  end

  context 'with filesystem events' do
    let(:mode) { 'evented_manual' }

    it 'runs after registering a new autoload and ignores a repeated notification' do
      app.request
      path = File.join(app.root, 'extras/exchange.rb')
      File.write(path, "class Exchange; end")
      notification = "changes #{JSON.generate([[], [path], []])}"
      expect(app.request(notification)).to include('prepares' => 1, 'unloads' => 0)
      expect(app.request(notification)).to include('prepares' => 1, 'unloads' => 0, 'notifications' => [])
    end
  end
end
