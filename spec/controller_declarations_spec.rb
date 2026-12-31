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
    'layout template', 'layout "page_#{template}"', 'before_save :record', 'helper_method :record',
    'rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to root_path }', 'rescue_from(KeyError) { head :not_found }'
  ].each do |declaration|
    it "patches next to #{declaration} until it changes" do
      before = parse(declaration)
      expect(parse("#{declaration}; def edit = 2").changes_from(before).map(&:name)).to eq([:edit])
      expect { parse('').changes_from(before) }.to raise_error(Incrementally::Unsupported)
    end
  end

  ['layout false; def _layout = false', 'def self.before_action(name) = nil; before_action :record'].each do |declaration|
    it "reloads when a method competes with #{declaration}" do
      expect { parse(declaration) }.to raise_error(Incrementally::Unsupported)
    end
  end

  it 'checks the order of declarations' do
    before = parse('before_action :start; before_action :finish')
    after = parse('before_action :finish; before_action :start')

    expect { after.changes_from(before) }.to raise_error(Incrementally::Unsupported)
  end
end
