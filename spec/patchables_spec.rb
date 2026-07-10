# frozen_string_literal: true

require 'active_record'
require 'action_controller'

RSpec.describe Incrementally::Patchables do
  def matches(target, code)
    node = Prism.parse(code).value.statements.body.first
    described_class::DECLARATIONS.select { |rule| rule.handles?(target, node) }
  end

  it 'leaves declarations for other rules alone, including on Rails subclasses' do
    model = Class.new(ActiveRecord::Base)
    controller = Class.new(ActionController::Base)

    expect(matches(model, 'validates :name, presence: true')).to eq([described_class::Model])
    expect(matches(controller, 'before_action :load')).to eq([described_class::Controller])
    [model, controller].each do |target|
      expect(matches(target, 'delegate :name, to: :user')).to eq([described_class::Delegation])
      expect(matches(target, 'custom :order')).to be_empty
    end
  end

  it 'runs conflict checks for every matching rule in the file' do
    model = Class.new(ActiveRecord::Base)
    code = 'class Order; scope :paid, -> { all }; delegate :name, to: :user; %s; end'

    ['def self.paid = 1', 'def name = 2'].each do |method|
      expect do
        Incrementally::Source.new(format(code, method), target: model)
      end.to raise_error(Incrementally::Unsupported, /declaration and a method/)
    end
  end
end
