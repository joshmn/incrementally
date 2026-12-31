# frozen_string_literal: true

RSpec.describe 'Editing templates' do
  let(:currency) { 'extras/currency.rb' }
  let(:page) { 'app/views/pages/show.html.erb' }
  let(:partial) { 'app/views/pages/_price.html.erb' }
  let(:layout) { 'app/views/layouts/pages.html.erb' }
  let(:mode) { 'incremental' }

  let(:app) do
    Application.new(mode: mode) do |root|
      FileUtils.mkdir_p([File.join(root, 'app/views/pages'), File.join(root, 'app/views/layouts')])
      File.write(File.join(root, page), 'page <%= render "price" %>')
      File.write(File.join(root, partial), 'price <%= Currency.new.symbol %>')
      File.write(File.join(root, layout), 'layout <%= yield %>')
      File.write(File.join(root, 'app/controllers/pages_controller.rb'), <<~CODE)
        class PagesController < ActionController::Base
          def show; end
        end
      CODE
    end
  end

  after { app.close }

  def visit = app.request('/page')

  it 'refreshes a page, a partial and a layout without unloading any classes' do
    first = visit
    app.edit(partial, from: 'price', to: 'cost')
    edited_partial = visit
    app.edit(layout, from: 'layout', to: 'frame')
    edited_layout = visit
    app.edit(page, from: 'page', to: 'sheet')
    edited_page = visit

    expect(first['body']).to eq('layout page price $')
    expect(edited_partial['body']).to eq('layout page cost $')
    expect(edited_layout['body']).to eq('frame page cost $')
    expect(edited_page).to include('body' => 'frame sheet cost $', 'unloads' => 0, 'patches' => [], 'notifications' => [],
                                   'identity' => first['identity'], 'prepares' => first['prepares'])
  end

  it 'patches Ruby saved along with a template' do
    first = visit
    app.edit(partial, from: 'price', to: 'cost')
    app.edit(currency, from: '$', to: 'EUR')
    edited = visit

    expect(edited).to include('body' => 'layout page cost EUR', 'unloads' => 0, 'patches' => [['symbol']],
                              'identity' => first['identity'], 'prepares' => first['prepares'] + 1)
    expect(visit).to include('body' => 'layout page cost EUR', 'unloads' => 0, 'patches' => [])
  end

  it 'finds a template added after Rails looked for it and notices one was removed' do
    visit
    variant = 'app/views/pages/show.html.erb'
    File.rename(File.join(app.root, variant), File.join(app.root, 'show.html.erb'))
    missing = visit
    File.write(File.join(app.root, variant), 'back')

    expect(missing).to satisfy { |result| result['error'] == 'ActionController::MissingExactTemplate' || result['status'] == 204 }
    expect(visit).to include('body' => 'layout back', 'unloads' => 0)
  end

  it 'reloads once for a template saved with Ruby it cannot patch and names the file' do
    visit
    app.edit(partial, from: 'price', to: 'cost')
    app.edit(currency, from: 'class Currency', to: "class Currency\n  CODE = 'USD'")
    edited = visit

    expect(edited).to include('body' => 'layout page cost $', 'unloads' => 1, 'patches' => [])
    expect(edited['logs']).to contain_exactly(include('unsupported edit', currency))
    expect(visit).to include('body' => 'layout page cost $', 'unloads' => 1, 'notifications' => [])
  end

  it 'reloads for a route saved with a template' do
    visit
    app.edit(partial, from: 'price', to: 'cost')
    app.edit('config/routes.rb', from: "get '/page'", to: "get '/sheet', to: 'pages#show'\n  get '/page'")

    expect(app.request('/sheet')).to include('body' => 'layout page cost $', 'unloads' => 1)
  end

  context 'with the evented watcher' do
    let(:mode) { 'evented' }

    it 'patches Ruby saved along with a template' do
      visit
      app.edit(partial, from: 'price', to: 'cost')
      app.edit(currency, from: '$', to: 'EUR')
      app.request('wait_for_change')
      edited = nil
      Timeout.timeout(6) do
        loop do
          edited = visit
          break if edited['body'].include?('cost')

          sleep(0.02)
        end
      end

      expect(edited).to include('body' => 'layout page cost EUR', 'unloads' => 0)
    end
  end
end
