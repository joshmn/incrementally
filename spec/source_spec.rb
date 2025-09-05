# frozen_string_literal: true

RSpec.describe Incrementally::Source do
  def changes(before, after)
    described_class.new(after).changes_from(described_class.new(before)).map(&:name)
  end

  let(:source) do
    <<~RUBY
      class Invoice < Record
        TAX = 2
        attr_reader :amount

        def total(rate: TAX)
          amount * rate
        end

        protected

        def label
          "Total"
        end
      end
    RUBY
  end

  it 'updates later method locations when lines move' do
    expect(changes(source, source.sub('amount * rate', "value = amount\n    value * rate"))).to eq(%i[total label])
  end

  it 'supports a receiver and an instance method sharing a name' do
    code = 'class X; def self.x = 1; def x = 2; end'
    expect(changes(code, code.sub('2', '3'))).to eq([:x])
  end

  it 'rejects dynamic owners of qualified class declarations' do
    expect { described_class.new('class lookup()::Quote; def price = 1; end') }.to raise_error(Incrementally::Unsupported)
  end
end
