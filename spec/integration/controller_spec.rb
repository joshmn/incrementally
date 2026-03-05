# frozen_string_literal: true

RSpec.describe 'Editing a controller with action callbacks' do
  let(:file) { 'app/controllers/labels_controller.rb' }
  let(:app) do
    Application.new(mode: 'incremental') do |root|
      File.write(File.join(root, file), <<~RUBY)
        class LabelsController < ActionController::Base
          layout false
          before_action :start, :finish
          before_action :stamp, if: :enabled?
          skip_before_action :finish, only: %i[show]

          def show
            render json: { value: @value, action: 'first' }
          end

          private

          def start
            @value = []
          end

          def finish
            @value << 'finished'
          end

          def enabled?
            true
          end

          def stamp
            raise ArgumentError
          rescue ArgumentError
            @value << 'old'
          ensure
            @value << 'once'
          end
        end
      RUBY
    end
  end

  before { app.request }
  after { app.close }

  it 'patches an action and a private callback without registering it again' do
    app.edit(file, from: 'first', to: 'second')
    app.edit(file, from: 'old', to: 'updated')

    expect(app.request).to include(
      'body' => { 'value' => %w[updated once], 'action' => 'second' },
      'unloads' => 0, 'prepares' => 1, 'patches' => [%w[show stamp]]
    )
  end

  it 'uses the new implementation of a callback condition' do
    app.edit(file, from: 'true', to: 'false')

    expect(app.request).to include('body' => include('value' => []), 'patches' => [['enabled?']], 'unloads' => 0)
  end

  it 'reloads after an edit to the skip list and patches subsequent edits' do
    app.edit(file, from: 'only: %i[show]', to: 'except: %i[show]')
    reloaded = app.request
    app.edit(file, from: 'first', to: 'second')

    expect([reloaded, app.request]).to match([
      include('body' => include('value' => %w[finished old once]), 'unloads' => 1, 'patches' => []),
      include('body' => include('action' => 'second'), 'unloads' => 1, 'patches' => [['show']])
    ])
  end

  it 'reloads when the layout changes' do
    app.edit(file, from: 'layout false', to: "layout 'print'")

    expect(app.request).to include('unloads' => 1, 'patches' => [])
  end
end
