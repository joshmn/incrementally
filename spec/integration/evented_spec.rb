# frozen_string_literal: true

RSpec.describe 'Rails evented reloading' do
  let(:controller) { 'app/controllers/labels_controller.rb' }

  def wait_for_response(app)
    Timeout.timeout(8) do
      loop do
        result = app.request
        return result if yield(result)

        sleep(0.05)
      end
    end
  end

  it 'patches an action and its arguments without taking snapshots' do
    app = Application.new(mode: 'evented')
    first = app.request
    sleep(0.5)
    app.edit(controller, from: 'text: label.call', to: 'text: label.call.upcase')
    edited = wait_for_response(app) { |r| r.fetch('body').fetch('text') == 'ITEM TEA 10 USD' }
    expect(edited).to include('patches' => [['show']], 'identity' => first.fetch('identity'), 'unloads' => 0)

    app.edit(controller, from: 'def show', to: 'def show(option = nil)')
    app.edit(controller, from: 'label.call.upcase', to: 'label.call.downcase')
    signature = wait_for_response(app) { |r| r.fetch('body').fetch('text') == 'item tea 10 usd' }
    expect(signature).to include('patches' => [['show']], 'unloads' => 0)

    app.edit(controller, from: 'label.call.downcase', to: 'label.call')
    recovered = wait_for_response(app) { |r| r.fetch('body').fetch('text') == 'Item Tea 10 USD' }
    expect(recovered).to include('patches' => [['show']], 'unloads' => 0, 'scans' => 0)
  ensure
    app.close if app
  end

  it 'reloads a cached class once and resumes patching after the cache is removed' do
    file = 'extras/currency.rb'
    app = Application.new(mode: 'evented') do |root|
      File.write(File.join(root, file), <<~RUBY)
        class Currency
          def self.code = @code ||= 'USD'
          def symbol = self.class.code
        end
      RUBY
    end

    expect(app.request.fetch('body')).to include('currency' => 'USD')
    sleep(0.5)
    app.edit(file, from: 'USD', to: 'EURO')
    edited = wait_for_response(app) { |r| r.fetch('notifications').any? }
    expect(edited.fetch('body')).to include('currency' => 'EURO')
    expect(edited.fetch('notifications')).to contain_exactly(include('reason' => 'class_state'))
    expect(edited).to include('patches' => [], 'unloads' => 1, 'scans' => 0)
    expect(app.request).to include('notifications' => [], 'unloads' => 1)

    app.edit(file, from: '@code ||= ', to: '')
    wait_for_response(app) { |r| r.fetch('unloads') == 2 }
    app.edit(file, from: 'EURO', to: 'CAD')
    patched = wait_for_response(app) { |r| r.fetch('notifications').any? }
    expect(patched).to include('patches' => [['code']], 'unloads' => 2)
    expect(patched.fetch('body')).to include('currency' => 'CAD')
  ensure
    app.close if app
  end

  it 'picks up an already saved caller when only the new file has been reported' do
    app = Application.new(mode: 'evented_manual')
    first = app.request
    extra = File.join(app.root, 'extras/exchange.rb')
    caller_path = File.join(app.root, controller)
    File.write(extra, "class Exchange; def self.code = 'EUR'; end")
    app.edit(controller, from: 'currency: Currency.new.symbol', to: 'currency: Exchange.code')

    added = app.request("changes #{JSON.generate([[], [extra], []])}")
    expect(added.fetch('body')).to include('currency' => 'EUR')
    expect(added).to include('patches' => [['show']], 'identity' => first.fetch('identity'))
    expect(added).to include('unloads' => 0, 'scans' => 0)
    expect(added.fetch('notifications').first.fetch('paths')).to contain_exactly(extra, caller_path)

    delayed = app.request("changes #{JSON.generate([[caller_path], [], []])}")
    expect(delayed.fetch('body')).to eq(added.fetch('body'))
    expect(delayed).to include('notifications' => [], 'unloads' => 0)
  ensure
    app.close if app
  end

  it 'registers a new class when the caller is reported first' do
    app = Application.new(mode: 'evented_manual')
    app.request
    extra = File.join(app.root, 'extras/exchange.rb')
    caller_path = File.join(app.root, controller)
    File.write(extra, "class Exchange; def self.code = 'EUR'; end")
    app.edit(controller, from: 'currency: Currency.new.symbol', to: 'currency: Exchange.code')

    edited = app.request("changes #{JSON.generate([[caller_path], [], []])}")
    expect(edited).to include('patches' => [['show']], 'unloads' => 0, 'scans' => 0)
    expect(edited.fetch('body')).to include('currency' => 'EUR')
    expect(edited.fetch('notifications').first.fetch('autoloads')).to eq(extra => 'Exchange')
    expect(edited.fetch('notifications').first.fetch('paths')).to contain_exactly(extra, caller_path)

    delayed = app.request("changes #{JSON.generate([[], [extra], []])}")
    expect(delayed.fetch('body')).to eq(edited.fetch('body'))
    expect(delayed).to include('notifications' => [], 'unloads' => 0)
  ensure
    app.close if app
  end

  it 'ignores a delayed addition for a class the caller has not used yet' do
    app = Application.new(mode: 'evented_manual')
    app.request
    extra = File.join(app.root, 'app/models/catalog/exchange.rb')
    caller_path = File.join(app.root, controller)
    File.write(extra, "class Catalog::Exchange; def self.code = 'EUR'; end")
    app.edit(controller, from: 'Currency.new.symbol', to: "params[:euro] ? Catalog::Exchange.code : 'USD'")

    edited = app.request("changes #{JSON.generate([[caller_path], [], []])}")
    expect(edited.fetch('notifications').first.fetch('autoloads')).to eq(extra => 'Catalog::Exchange')
    expect(edited.fetch('body')).to include('currency' => 'USD')
    delayed = app.request("changes #{JSON.generate([[], [extra], []])}")
    expect(delayed).to include('notifications' => [], 'unloads' => 0)
    expect(app.request('/label?euro=1').fetch('body')).to include('currency' => 'EUR')
  ensure
    app.close if app
  end

  it 'registers new files with Zeitwerk and reloads after deletion' do
    app = Application.new(mode: 'evented')
    app.request
    sleep(0.5)
    file = File.join(app.root, 'extras/extra.rb')
    File.write(file, 'class Extra; end')
    added = wait_for_response(app) { |r| r.fetch('notifications').any? }
    expect(added).to include('status' => 200, 'unloads' => 0, 'scans' => 0)
    expect(added['notifications'].first.fetch('autoloads').values).to eq(['Extra'])
    expect(added.fetch('logs')).to contain_exactly(include('Registered Extra for autoload (extras/extra.rb)'))

    File.delete(file)
    removed = wait_for_response(app) { |r| r.fetch('unloads') > added.fetch('unloads') }
    expect(removed).to include('status' => 200, 'patches' => [], 'scans' => 0)
  ensure
    app.close if app
  end

  it 'coalesces rapid saves with custom timing and logs only the last version' do
    app = Application.new(mode: 'evented_tuned')
    app.request
    sleep(0.5)

    app.edit(controller, from: 'text: label.call', to: 'text: label.call.upcase')
    app.edit(controller, from: 'text: label.call.upcase', to: 'text: label.call.downcase')
    edited = wait_for_response(app) { |r| r.fetch('body').fetch('text') == 'item tea 10 usd' }
    expect(edited).to include('patches' => [['show']], 'unloads' => 0, 'scans' => 0)
    expect(edited.fetch('logs').one?).to be(true)
    sleep(0.2)
    expect(app.request).to include('patches' => [], 'logs' => [], 'unloads' => 0)
  ensure
    app.close if app
  end
end
