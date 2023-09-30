# frozen_string_literal: true

RSpec.describe Incrementally do
  let(:code) { 'class Quote; def amount = 10; end' }

  around do |example|
    Object.class_eval(code)
    example.run
  ensure
    Object.send(:remove_const, :Quote)
  end

  it 'changes the method on an existing instance' do
    quote = Quote.new
    expect(quote.amount).to eq(10)
    described_class.update(Quote, code, code.sub('10', '20'))
    expect(quote.amount).to eq(20)
  end
end
