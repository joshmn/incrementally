# frozen_string_literal: true

RSpec.describe 'Explaining a full reload' do
  let(:currency) { 'extras/currency.rb' }
  let(:controller) { 'app/controllers/labels_controller.rb' }
  let(:mode) { 'incremental' }
  let(:app) { Application.new(mode: mode) }

  after { app.close }

  it 'identifies the declaration that rejected the batch without printing its arguments' do
    app.request
    app.edit(currency, from: '$', to: 'EUR')
    app.edit('app/models/product.rb', from: 'presence: true', to: "presence: { message: 'private message' }")
    result = app.request
    product = File.join(app.root, 'app/models/product.rb')
    event = result.fetch('notifications').fetch(0)

    expect(result).to include(
      'body' => include('currency' => 'EUR'), 'patches' => [], 'unloads' => 1,
      'logs' => [include('app/models/product.rb:4', 'validates', currency)],
      'notifications' => [include('reason' => 'unsupported_edit', 'path' => product, 'line' => 4,
                                  'detail' => include('validates'), 'paths' => contain_exactly(product, File.join(app.root, currency)))]
    )
    expect([event, result['logs']].to_s).not_to include('private message')
  end

  it 'reloads an opted-out file, including the edit that removes the marker' do
    app.request
    marker = "# incrementally: off\n"
    app.edit(currency, from: 'class Currency', to: "#{marker}class Currency")
    opted_out = app.request
    app.edit(currency, from: '$', to: 'EUR')
    edited = app.request
    app.edit(currency, from: marker, to: '')
    restored = app.request
    app.edit(currency, from: 'EUR', to: 'JPY')

    expect([opted_out, edited, restored, app.request]).to match([
      include('unloads' => 1, 'logs' => [include('extras/currency.rb:3', '# incrementally: off')]),
      include('unloads' => 2, 'body' => include('currency' => 'EUR'), 'patches' => []),
      include('unloads' => 3, 'logs' => [include('previous version')]),
      include('unloads' => 3, 'patches' => [['symbol']], 'body' => include('currency' => 'JPY'))
    ])
  end

  context 'with evented file changes' do
    let(:mode) { 'evented_manual' }

    it 'respects the opt-out on a newly added file' do
      extra = File.join(app.root, 'extras/discount.rb')
      app.request
      File.write(extra, "# incrementally: off\nclass Discount; end\n")
      result = app.request("changes #{JSON.generate([[], [extra], []])}")

      expect(result).to include('unloads' => 1, 'patches' => [], 'notifications' => [
        include('reason' => 'opted_out', 'path' => extra, 'line' => 1)
      ])
    end
  end

  context 'when another file keeps a reference to the method' do
    let(:app) do
      Application.new(mode: 'incremental') do |root|
        File.write(File.join(root, currency), <<~CODE)
          # incrementally: off
          class Currency
            def self.symbol = 'USD'
          end
        CODE

        File.write(File.join(root, controller), <<~CODE)
          class LabelsController < ActionController::API
            SAVED = Currency.method(:symbol)

            def show
              render json: [Currency.symbol, SAVED.call]
            end
          end
        CODE
      end
    end

    it 'reloads the consumer when the marked definition changes' do
      initial = app.request
      app.edit(currency, from: 'USD', to: 'EURO')

      expect([initial, app.request, app.request]).to match([
        include('body' => %w[USD USD]),
        include('body' => %w[EURO EURO], 'unloads' => 1, 'patches' => [],
                'notifications' => [include('reason' => 'opted_out', 'line' => 1)]),
        include('body' => %w[EURO EURO], 'unloads' => 1, 'notifications' => [])
      ])
    end
  end

  context 'when a module saves the original method' do
    let(:app) do
      Application.new(mode: 'incremental') do |root|
        File.write(File.join(root, 'extras/published_price.rb'), <<~CODE)
          module PublishedPrice
            def published_price
              @price ||= instance_method(:price)
              @price.bind_call(new)
            end
          end
        CODE

        File.write(File.join(root, controller), <<~CODE)
          class LabelsController < ActionController::API
            extend PublishedPrice

            def show
              render json: [price, self.class.published_price]
            end

            private

            def price = 10
          end
        CODE
      end
    end

    it 'rebuilds both prices on the first request and explains why' do
      initial = app.request
      app.edit(controller, from: '10', to: '250')

      expect([initial, app.request, app.request]).to match([
        include('body' => [10, 10]),
        include('body' => [250, 250], 'unloads' => 1, 'patches' => [],
                'logs' => [include('extras/published_price.rb:3', 'LabelsController#price')]),
        include('body' => [250, 250], 'unloads' => 1, 'notifications' => [])
      ])
    end
  end
end
