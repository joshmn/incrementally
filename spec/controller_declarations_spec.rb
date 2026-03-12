# frozen_string_literal: true

require 'action_controller'

RSpec.describe 'Controller declarations' do
  let(:controller) { Class.new(ActionController::Base) }

  def parse(declarations, target: controller)
    Incrementally::Source.new("class LabelsController; #{declarations}; def show = 1; end", target: target)
  end

  it 'accepts Rails callbacks with literal arguments and conditions' do
    source = parse(<<~RUBY)
      layout :template, except: %w[show index]
      prepend_before_action :find, unless: [:hidden?, :empty?]
      around_action :wrap, only: :show
      after_action :log
      skip_after_action :trace, raise: false
    RUBY

    expect(source.definitions.keys).to eq([[false, :show]])
  end

  [
    'before_action { record }', 'before_action handler', 'before_action :record, if: -> { enabled? }',
    'before_action :record, **options', 'before_action :record, only: [:show, action]',
    'before_action :record, if: enabled?', 'before_action MyFilter', 'self.before_action :record',
    'layout template', 'layout "page_#{template}"', 'layout false; def _layout = false',
    'def self.before_action(name) = nil; before_action :record', 'before_save :record'
  ].each do |declaration|
    it "leaves #{declaration} to Rails" do
      expect { parse(declaration) }.to raise_error(Incrementally::Unsupported)
    end
  end

  it 'rejects an unrelated class with a callback of the same name' do
    other = Class.new { def self.before_action(name) = nil }

    expect { parse('before_action :stamp', target: other) }.to raise_error(Incrementally::Unsupported)
  end

  it 'rejects a controller that overrides the callback macro' do
    controller.define_singleton_method(:before_action) { |name| name }

    expect { parse('before_action :stamp') }.to raise_error(Incrementally::Unsupported)
  end

  it 'checks the order of declarations' do
    before = parse('before_action :start; before_action :finish')
    after = parse('before_action :finish; before_action :start')

    expect { after.changes_from(before) }.to raise_error(Incrementally::Unsupported)
  end
end
