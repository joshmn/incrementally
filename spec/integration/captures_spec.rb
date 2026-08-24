# frozen_string_literal: true

RSpec.describe 'A consumer keeps a result from another file' do
  let(:label) { 'app/models/catalog/label.rb' }
  let(:controller) { 'app/controllers/labels_controller.rb' }

  def exercise(mode)
    app = Application.new(mode: mode) do |root|
      path = File.join(root, controller)
      source = File.read(path).sub('  def show', "  KIND = Catalog::Label.kind\n\n  def show")
      File.write(path, source.sub('kind: Catalog::Label.kind', 'kind: [KIND, Catalog::Label.kind]'))
    end
    request = mode == 'evented' ? 'wait_for_change' : '/label'
    results = [app.request]
    app.edit(label, from: 'retail', to: 'trade')
    results << app.request(request) << app.request
    app.edit(label, from: 'trade', to: 'export')
    results << app.request(request)
    path = File.join(app.root, controller)
    File.write(path, File.read(path).sub('KIND = Catalog::Label.kind', '').sub('[KIND, Catalog::Label.kind]', 'Catalog::Label.kind'))
    results << app.request(request)
    app.edit(label, from: 'export', to: 'direct')
    results << app.request(request)
  ensure
    app&.close
  end

  %w[incremental evented restricted].each do |mode|
    it "matches Rails after repeated saves and resumes patching with #{mode} settings" do
      reference = exercise('rails')
      results = exercise(mode)
      expect(results.map { |r| r.fetch('body') }).to eq(reference.map { |r| r.fetch('body') })
      expect(results.map { |r| r.fetch('unloads') }).to eq([0, 1, 1, 2, 3, 3])
      expect(results[1].fetch('logs')).to contain_exactly(include(controller, 'Catalog::Label.kind'))
      expect(results.last.fetch('patches')).to eq([['kind']])
    end
  end

  it 'rejects the whole batch before changing the first method' do
    app = Application.new(mode: 'incremental') do |root|
      File.write(File.join(root, 'extras/currency.rb'), <<~CODE)
        class Currency
          KIND = Catalog::Label.kind
          def symbol = KIND
        end
      CODE
    end
    app.request
    app.edit(controller, from: 'text: label.call', to: 'text: label.call.upcase')
    app.edit(label, from: 'retail', to: 'trade')
    result = app.request
    expect(result).to include('unloads' => 1, 'patches' => [],
                              'body' => include('text' => 'ITEM TEA 10 USD', 'currency' => 'trade'))
    expect(result.fetch('notifications')).to contain_exactly(include('paths' => contain_exactly(
      File.join(app.root, controller), File.join(app.root, label)
    )))
  ensure
    app&.close
  end
end
