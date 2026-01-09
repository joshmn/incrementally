# frozen_string_literal: true

require 'incrementally/integrations/lookbook'

RSpec.describe Incrementally::Integrations::Lookbook do
  let(:component) { '/store/widgets/button.rb' }
  let(:changes) { { modified: [component], added: [], removed: [] } }
  let(:preview) do
    Struct.new(:last_changes, :refreshes) do
      def updated?
        !last_changes.nil?
      end

      def execute_if_updated
        self.refreshes += 1
        self.last_changes = nil
      end
    end.new(changes, 0)
  end

  let(:integration) { described_class.new(preview, ['/store/ui', '/store/widgets']) }

  it 'defers the refresh until after the patch' do
    refresh = integration.prepare([component])
    expect(preview.refreshes).to eq(0)

    refresh.call
    expect(preview.refreshes).to eq(1)
    expect(integration.updated?).to be(false)
    expect(integration.prepare([component])).to be_nil
  end

  it 'leaves mismatched, mixed and structural batches to Rails' do
    template = '/store/widgets/button.html.erb'
    sibling = '/store/widgets_extra/button.rb'
    paths = [component, template, sibling]

    [
      { modified: ['/store/widgets/other.rb'] },
      { modified: [component, template] },
      { modified: [sibling] },
      { added: [component] },
      { removed: [component] },
      { modified: [] }
    ].each do |edit|
      preview.last_changes = changes.merge(edit)
      expect { integration.prepare(paths) }.to raise_error(Incrementally::Unsupported)
      expect(integration.updated?).to be(true)
    end
  end

  it 'preserves another save arriving during a patch' do
    refresh = integration.prepare([component])
    preview.last_changes = changes.dup

    expect { refresh.call }.to raise_error(Incrementally::Unsupported)
    expect(integration.updated?).to be(true)
    expect(preview.refreshes).to eq(0)
  end
end
