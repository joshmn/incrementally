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

  {
    'a reworded comment' => ["class X # old\nend", "class X # new\nend"],
    'a removed trailing comment' => ["class X # old\nend", "class X\nend"],
    'a comment replaced by a blank line' => ["class X\n  # old\nend", "class X\n\nend"],
    'comments added after the code' => ["class X\nend\n", "class X\nend\n\n# new\n# more\n"],
    'a block comment' => ["=begin\nold\n=end\nclass X; end", "=begin\nnew\n=end\nclass X; end"],
    'a comment after multibyte text' => ["class X; T = '€'; end # é", "class X; T = '€'; end # €€"],
    'comments around a heredoc' => [
      "class X\nT = [<<~A] # old\n  \#{1 # old\n  }\nA\nend", "class X\nT = [<<~A] # new one\n  \#{1 # newer\n  }\nA\nend"
    ]
  }.each do |edit, (before, after)|
    it "sees the same code after #{edit}" do
      expect(parse(after).same_code?(parse(before))).to be(true)
    end
  end

  {
    'a comment that moves the code' => ["class X\nend", "# new\nclass X\nend"],
    'a block comment that moves the code' => ["=begin\nold\n=end\nclass X; end", "=begin\nold\nnew\n=end\nclass X; end"],
    'commented out code' => ["class X\n  validate :a\nend", "class X\n  # validate :a\nend"],
    'a hash in a string' => ["class X; T = 'a # old'; end", "class X; T = 'a # new'; end"],
    'a hash in a heredoc' => ["class X\nT = <<~A\n  a # old\nA\nend", "class X\nT = <<~A\n  a # new\nA\nend"],
    'trailing heredoc whitespace' => ["class X\nT = <<~A\n  a \nA\nend", "class X\nT = <<~A\n  a\nA\nend"],
    'a frozen string directive' => ["# frozen_string_literal: true\nclass X; end", "# frozen_string_literal: false\nclass X; end"]
  }.each do |edit, (before, after)|
    it "sees different code after #{edit}" do
      expect(parse(after).same_code?(parse(before))).to be(false)
    end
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
