# frozen_string_literal: true

RSpec.describe Incrementally::ReloadCheck do
  class ReloadProbe
    attr_reader :calls, :others

    def initialize(updated: false, handled: true)
      @updated = updated
      @handled = handled
      @calls = []
    end

    def updated?
      calls << :updated?
      @updated
    end

    def reload_incrementally
      calls << :reload_incrementally
      yield if @handled
      @handled
    end

    def defer(others)
      @others = others
      calls << :defer
    end
  end

  let(:prepares) { [] }
  let(:code) { ReloadProbe.new(updated: true) }
  let(:reloaders) { [code] }
  let(:check) { described_class.new(reloaders: reloaders, code_reloader: code) { prepares << :prepare } }

  it 'polls the entire collection once before attempting the edit' do
    other = ReloadProbe.new
    reloaders << other
    expect(check.call).to be(false)
    expect(code.calls).to eq(%i[updated? reload_incrementally])
    expect(prepares).to eq([:prepare])
    expect(other.calls).to eq(%i[updated?])
  end

  context 'when the code reloader declines the batch' do
    let(:code) { ReloadProbe.new(updated: true, handled: false) }

    it 'leaves the prepare callbacks to Rails' do
      expect(check.call).to be(true)
      expect(code.calls).to eq(%i[updated? reload_incrementally])
      expect(prepares).to be_empty
    end
  end

  it 'honors reloaders registered later, including those before and after application code' do
    expect(check.call).to be(false)
    before = ReloadProbe.new(updated: true)
    after = ReloadProbe.new(updated: true)
    reloaders.unshift(before)
    reloaders << after

    expect(check.call).to be(true)
    expect(before.calls).to eq(%i[updated?])
    expect(after.calls).to eq(%i[updated?])
    expect(code.calls.last(2)).to eq(%i[updated? defer])
    expect(code.others).to eq([before, after])
    expect(prepares).to eq([:prepare])
  end

  it 'never gives another reloader permission to skip class unloading' do
    reloaders.clear
    expect(check.call).to be(false)
    other = ReloadProbe.new(updated: true)
    reloaders << other

    expect(check.call).to be(true)
    expect(other.calls).to eq(%i[updated?])
    expect(code.calls).to be_empty
  end
end
