# frozen_string_literal: true

require 'active_record'

RSpec.describe 'Model declarations' do
  let(:model) { Class.new(ActiveRecord::Base) }

  def parse(declarations, target: model)
    Incrementally::Source.new("class Order; #{declarations}; def total = 1; end", target: target)
  end

  it 'allows a method edit alongside unchanged Rails declarations' do
    declarations = <<~RUBY
      MAX_TOTAL = 150
      belongs_to :customer, optional: true
      has_many :items, -> { order(:id) }, dependent: :destroy
      has_one :receipt
      has_and_belongs_to_many :tags
      accepts_nested_attributes_for :items, reject_if: :all_blank
      validates :total, numericality: { greater_than: 0.0, less_than: MAX_TOTAL }
      validates :discount, inclusion: { in: 0..100 }
      validates_presence_of :customer
      validate :check_items
      before_validation :normalize
      before_save :calculate_tax, if: :taxable?
      after_save { update_balance }
      after_commit :notify, on: %i[create update]
      after_create_commit do
        send_receipt
      end
      after_destroy_commit :archive
      default_scope { order(:id) }
      scope :paid, -> { where(state: :paid) }
      enum :state, { pending: 0, paid: 1 }
      delegate :email, to: :customer, prefix: true
    RUBY

    before = parse(declarations)
    after = parse("#{declarations}def tax = 2")
    expect(after.changes_from(before).map(&:name)).to eq([:tax])
  end

  [
    ['belongs_to :customer', 'belongs_to :customer, optional: true'],
    ['before_save :start; before_save :finish', 'before_save :finish; before_save :start'],
    ['before_save { start }', 'before_save { finish }'],
    ['has_many :items, -> { distinct }', 'has_many :items, -> { all }'],
    ['default_scope { all }', 'default_scope { where(paid: true) }'],
    ['enum :state, %i[paid pending]', 'enum :state, %i[pending paid]'],
    ['validates :name, presence: true', ''],
    ['', 'after_commit :notify']
  ].each do |before, after|
    it "reloads when changing #{before} to #{after}" do
      expect { parse(after).changes_from(parse(before)) }.to raise_error(Incrementally::Unsupported, /declaration changed/)
    end
  end

  [
    'after_commit method(:notify)', 'validate :check, if: -> { active? }', 'after_commit(&method(:notify))',
    'before_save { @@total ||= total }', 'after_save { save_for_later(method(:total)) }',
    'after_save { self.class.instance_variable_set(:@amount, total) }',
    'scope :paid, -> { where(price: class_variable_get(:@@price)) }',
    'has_many :items do; def amount = 1; end', 'has_many :items, -> { where(line: __LINE__) }',
    'default_scope build_scope', 'default_scope { @@cached ||= all }', 'enum(:state) { total }',
    'validates :name, length: { maximum: MAX }', 'validates :name, length: { maximum: MAX }; MAX = 2',
    'validates :total, inclusion: { in: 0..maximum }', 'validates :total, inclusion: { in: Other::LIMIT }',
    'validates :name, length: { maximum: maximum_length }', 'has_many :items, **options',
    'scope :paid, method(:paid_orders)', 'scope :paid, -> { all }; def self.paid = nil',
    'delegate :total, to: :cart', 'delegate :email, to: :customer, prefix: true; def customer_email = nil',
    'delegate :tax, to: :class; def self.tax = 1', 'before_action :load', 'def self.validate = nil; validate :check'
  ].each do |declaration|
    it "leaves #{declaration} to Rails" do
      expect { parse(declaration) }.to raise_error(Incrementally::Unsupported)
    end
  end

  it 'reloads for a change to a constant used in a validation' do
    source = 'MAX = 100; validates :total, numericality: { less_than: MAX }'

    expect { parse(source.sub('100', '200')).changes_from(parse(source)) }.to raise_error(Incrementally::Unsupported, /MAX changed/)
  end

  it 'rejects callbacks registered by an override' do
    model.define_singleton_method(:before_save) { |&block| block.call }

    expect { parse('before_save { calculate_tax }') }.to raise_error(Incrementally::Unsupported, /before_save/)
  end

  it 'rejects a model that overrides a Rails declaration' do
    model.define_singleton_method(:validates) { |name| name }

    expect { parse('validates :total, presence: true') }.to raise_error(Incrementally::Unsupported, /validates/)
  end

  it 'rejects unrelated classes with lookalike declarations' do
    other = Class.new { def self.validates(*) = nil }

    expect { parse('validates :total, presence: true', target: other) }.to raise_error(Incrementally::Unsupported)
  end

  it 'rejects a custom hook on an Active Record model' do
    model.define_singleton_method(:singleton_method_added) { |name| name }
    source = parse('def self.price = 1')

    expect(source.definitions.fetch([true, :price]).ordinary_hook?(model)).to be(false)
  end
end
