# frozen_string_literal: true

RSpec.describe Incrementally::Source do
  let(:code) { 'class Quote; def amount = 10; def tax = 2; end' }
  let(:original) { described_class.new(code) }

  def changes(text)
    described_class.new(text).changes_from(original)
  end

  it 'finds the one method that changed' do
    expect(changes(code.sub('10', '20'))).to eq(amount: 'def amount = 20')
    expect(changes(code)).to be_empty
  end

  it 'leaves a rename alone' do
    expect { changes(code.sub('amount', 'total')) }.to raise_error(Incrementally::Unsupported)
  end

  it 'skips classes with a superclass or duplicate definitions' do
    expect { changes(code.sub('Quote', 'Quote < Object')) }.to raise_error(Incrementally::Unsupported)
    expect { changes(code.sub('tax', 'amount')) }.to raise_error(Incrementally::Unsupported)
  end
end
