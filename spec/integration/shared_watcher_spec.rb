# frozen_string_literal: true

RSpec.describe 'Other Rails reloaders' do
  it 'honors a second watcher on the same file and resumes patching unrelated edits' do
    app = Application.new(mode: 'shared')
    app.request
    app.edit('extras/currency.rb', from: '$', to: '£')
    shared = app.request
    expect(shared).to include('refreshes' => 1, 'unloads' => 1, 'patches' => [])
    expect(shared.fetch('logs')).to contain_exactly(include('Full Rails reload (other watcher) extras/currency.rb'))
    expect(shared.fetch('body').fetch('currency')).to eq('£')

    app.edit('app/models/catalog/label.rb', from: '10 USD', to: '20 USD')
    edited = app.request
    expect(edited).to include('refreshes' => 1, 'unloads' => 1, 'patches' => [['price']])
    expect(edited.fetch('body').fetch('text')).to end_with('20 USD')
  ensure
    app.close if app
  end
end
