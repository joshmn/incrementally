# frozen_string_literal: true

RSpec.describe 'Editing a file Rails has not loaded' do
  let(:currency) { 'extras/currency.rb' }
  let(:label) { 'app/models/catalog/label.rb' }
  let(:app) do
    Application.new(mode: 'incremental') do |root|
      FileUtils.mkdir_p(File.join(root, 'extras/shipping'))
      File.write(File.join(root, 'extras/discount.rb'), "class Discount\n  AMOUNT = 1\nend\n")
      File.write(File.join(root, 'extras/shipping/zone.rb'), "module Shipping\n  class Zone\n    AMOUNT = 1\n  end\nend\n")
    end
  end

  after { app.close }

  it 'keeps the app loaded and uses the saved version when something finally needs it' do
    app.request
    app.edit('extras/discount.rb', from: '1', to: '2')
    app.edit('extras/shipping/zone.rb', from: '1', to: '3')
    unused = app.request
    app.edit(currency, from: "'$'", to: '[Discount::AMOUNT, Shipping::Zone::AMOUNT].join')
    used = app.request

    expect(unused).to include('unloads' => 0, 'patches' => [], 'notifications' => [])
    expect(used).to include('unloads' => 0, 'patches' => [['symbol']], 'body' => include('currency' => '23'))
  end

  it 'patches a loaded file saved in the same batch' do
    app.request
    app.edit('extras/discount.rb', from: '1', to: '2')
    app.edit(currency, from: '$', to: 'EUR')

    expect(app.request).to include('unloads' => 0, 'patches' => [['symbol']], 'body' => include('currency' => 'EUR'))
  end

  it 'reloads for the next unsupported edit once the file has been loaded' do
    app.request
    app.edit(currency, from: "'$'", to: 'Discount::AMOUNT.to_s')
    app.request
    app.edit('extras/discount.rb', from: '1', to: '2')

    expect(app.request).to include('unloads' => 1, 'patches' => [], 'body' => include('currency' => '2'))
  end

  it 'still reloads for a schema change' do
    app.request
    FileUtils.mkdir_p(File.join(app.root, 'db'))
    File.write(File.join(app.root, 'db/schema.rb'), "ActiveRecord::Schema.define {}\n")

    expect(app.request).to include('unloads' => 1, 'patches' => [])
  end
end
