# frozen_string_literal: true

RSpec.describe Incrementally::ParsedFile do
  def parse(text)
    described_class.new(text)
  end

  it 'ignores ordinary colon comments before a directive and inside the class' do
    text = "# TODO: simplify\n# frozen_string_literal: true\nclass Example\n  # id: 123\nend"
    expect(parse(text).directive).to eq('true')
  end

  it 'respects an explicit false directive' do
    expect(parse("# frozen_string_literal: false\nclass Example; end").directive).to eq('false')
  end

  it 'ignores a misplaced frozen string comment' do
    expect(parse("class Example\n  # frozen_string_literal: true\nend").directive).to be_nil
  end

  it 'ignores a directive after a semicolon even when the first statement comes later' do
    expect(parse("; # frozen_string_literal: true\nclass Example; end").directive).to be_nil
  end

  it 'rejects contradictory directives' do
    source = "# frozen_string_literal: false\n# frozen_string_literal: true\nclass Example; end"
    expect { parse(source) }.to raise_error(Incrementally::Unsupported)
  end

  it 'rejects a directive that changes the source encoding' do
    expect { parse("# coding: us-ascii\nclass Example; end") }.to raise_error(Incrementally::Unsupported)
  end

  it 'recognizes the opt-out with Windows line endings and a Ruby header' do
    text = "# frozen_string_literal: true\r\n\r\n# incrementally: off\r\nclass Example; end"
    expect { parse(text) }.to raise_error(Incrementally::OptedOut) { |error| expect(error.line).to eq(3) }
  end

  it 'ignores marker text in a string' do
    expect { parse("class Example; def text = '# incrementally: off'; end") }.not_to raise_error
  end

  it 'does not print source values for syntax errors' do
    expect { parse("class Example\n  def secret = 'sensitive' ]\nend") }.to raise_error(Incrementally::Unsupported, 'Ruby syntax error')
  end

  it 'identifies incomplete input when Prism supports it without exposing the source' do
    message = Prism::Result.method_defined?(:continuable?) ? 'Incomplete Ruby source' : 'Ruby syntax error'
    expect { parse("class Example\n  def secret = 'sensitive") }.to raise_error(Incrementally::Unsupported, message)
  end
end
