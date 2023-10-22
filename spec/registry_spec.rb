# frozen_string_literal: true

RSpec.describe Incrementally::Registry do
  it 'uses the last save when reverting a change' do
    Dir.mktmpdir do |root|
      path = File.join(root, 'quote.rb')
      code = 'class Quote; def amount = 10; end'
      File.write(path, code)
      load path
      registry = described_class.new
      registry.record(target: Quote, path: path)
      quote = Quote.new

      File.write(path, code.sub('10', '20'))
      registry.update(path)
      expect(quote.amount).to eq(20)
      File.write(path, code)
      registry.update(path)
      expect(quote.amount).to eq(10)
    ensure
      Object.send(:remove_const, :Quote)
    end
  end
end
