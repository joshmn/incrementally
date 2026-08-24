# frozen_string_literal: true

require 'bundler/setup'
require 'action_controller/railtie'
require 'active_record/railtie'
require 'active_job/railtie'
require 'action_mailer/railtie'
require 'action_cable/engine'
require 'action_mailbox'
require 'action_mailbox/base'
require 'tmpdir'
require 'json'
require 'incrementally' if ARGV.first == 'incremental'

class TestConnection
  def logger = Rails.logger
  def identifiers = []
  def config = ActionCable.server.config
end

class FrameworkApp < Rails::Application
  config.root = Dir.pwd
  config.load_defaults(Rails.gem_version.segments.first(2).join('.'))
  config.autoload_paths << config.root.join('extras')
  config.eager_load = false
  config.enable_reloading = true
  config.logger = Logger.new(nil)
  config.action_mailer.delivery_method = :test
  config.action_cable.mount_path = nil
end

def write(name, code)
  File.write("extras/#{name.to_s.underscore}.rb", code)
end

def check(key, header, before, after, hosts = {}, &probe)
  name = header.split.fetch(1).delete_suffix(';')
  write(name, "#{header}; #{before}; end")
  hosts.each { |host, code| write(host, code) }
  @checks[key] = [name, "#{header}; #{after}; end", probe]
end

def action(channel, name)
  channel.new(TestConnection.new, 'channel').perform_action('action' => name)
end

def cycle(&block)
  Rails.application.executor.wrap { Rails.application.reloader.wrap(&block) }
end

Dir.mkdir('extras')
Dir.mkdir('config')
File.write('config/database.yml', "development:\n  adapter: sqlite3\n  database: audit.sqlite3\n")
@checks = {}

check(:model, 'class Parcel < ActiveRecord::Base', 'def fee = 1; def self.rate = 2',
      'def fee = 3; def self.rate = 4; def self.extra = 5') do |edited|
  [Parcel.new.fee, Parcel.rate, Parcel.all.rate, (Parcel.all.extra if edited)]
end

check(:model_concern, 'module ParcelRates; extend ActiveSupport::Concern',
      'def fee = 1; class_methods do; def rate = 2; end',
      'def fee = 3; class_methods do; def rate = 4; def extra = 5; end',
      RateCard: 'class RateCard < ActiveRecord::Base; self.table_name = "parcels"; include ParcelRates; end') do |edited|
  [RateCard.new.fee, RateCard.all.rate, (RateCard.all.extra if edited)]
end

check(:attribute, 'class Receipt < ActiveRecord::Base', '', 'def title = super.upcase') { Receipt.new(title: 'abc').title }
check(:validation, 'class Order < ActiveRecord::Base; validate :check', 'def check = nil',
      'def check = errors.add(:base, :invalid)') { Order.new.valid? }
check(:scope, 'class Ticket < ActiveRecord::Base', '', 'def self.default_scope = where(visible: true)') { Ticket.count }
check(:edited_scope, 'class Pass < ActiveRecord::Base', 'def self.default_scope = where(visible: true)',
      'def self.default_scope = where(visible: false)') { Pass.pluck(:visible) }
check(:scope_helper, 'class Invoice < ActiveRecord::Base; def self.default_scope = where(visible: desired)',
      'def self.desired = true', 'def self.desired = false') { Invoice.pluck(:visible) }
check(:table, 'class Account < ActiveRecord::Base', 'def self.table_name = "customers"', 'def self.table_name = "suppliers"') do
  [Account.table_name, Account.column_names, Account.pluck(:title)]
end
check(:table_helper, 'class Client < ActiveRecord::Base; def self.table_name = source',
      'def self.source = "customers"', 'def self.source = "suppliers"') { [Client.table_name, Client.pluck(:title)] }
check(:external_table, 'class InventorySource', 'def self.current = "customers"', 'def self.current = "suppliers"',
      Inventory: 'class Inventory < ActiveRecord::Base; def self.table_name = InventorySource.current; end') do
  [Inventory.table_name, Inventory.pluck(:title)]
end
check(:table_assignment, 'class LedgerSource', 'def self.current = "customers"', 'def self.current = "suppliers"',
      Ledger: 'class Ledger < ActiveRecord::Base; self.table_name = LedgerSource.current; end') do
  [Ledger.table_name, Ledger.pluck(:title)]
end
check(:stored_fee, 'class FeeSchedule', 'def self.amount = 5', 'def self.amount = 9',
      Fee: 'class Fee; @fee = FeeSchedule.amount; def self.amount = @fee; end') { Fee.amount }
check(:type, 'class PriorityType < ActiveModel::Type::Integer', '', 'def serialize(value) = value + 10',
      Task: 'class Task < ActiveRecord::Base; attribute :priority, PriorityType.new; end') do
  record = Task.create!(priority: 3)
  Task.connection.select_value("SELECT priority FROM tasks WHERE id = #{record.id}")
end
check(:model_name, 'class Book < ActiveRecord::Base; def self.table_name = "parcels"',
      'def self.model_name = ActiveModel::Name.new(self, nil, "Novel")',
      'def self.model_name = ActiveModel::Name.new(self, nil, "Essay")') { [Book.model_name.element, Book.new.to_partial_path] }
check(:prefix, 'module Store', 'def self.table_name_prefix = "new_"', 'def self.table_name_prefix = "old_"',
      Bin: 'class Bin < ActiveRecord::Base; def self.table_name_prefix = Store.table_name_prefix; end') { [Bin.table_name, Bin.first.title] }
check(:sti, 'class Truck < Vehicle', '', 'def self.inheritance_column = "title"',
      Vehicle: 'class Vehicle < ActiveRecord::Base; end') { Truck.count }
check(:primary_key, 'class Warehouse < ActiveRecord::Base', 'def self.primary_key = "id"', 'def self.primary_key = "title"',
      Item: 'class Item < ActiveRecord::Base; belongs_to :warehouse; end') do
  [Warehouse.primary_key, Item.reflect_on_association(:warehouse).association_primary_key]
end
check(:association, 'class Depot < ActiveRecord::Base', 'def self.primary_key = "id"', 'def self.primary_key = "title"',
      Box: 'class Box < ActiveRecord::Base; belongs_to :depot; end') { [Depot.primary_key, Box.joins(:depot).to_sql] }

sale = 'def sale = mail(subject: "old", body: "message")'
offer = 'def sale = mail(subject: "new", body: "message"); def offer = mail(subject: "offer", body: "message")'
check(:mailer, 'class ShopMailer < ActionMailer::Base', sale, offer) do |edited|
  [ShopMailer.sale.message.subject, (ShopMailer.offer.message.subject if edited)]
end
check(:mailer_concern, 'module Notifications; extend ActiveSupport::Concern', sale, offer,
      UserMailer: 'class UserMailer < ActionMailer::Base; include Notifications; end') do |edited|
  [UserMailer.sale.message.subject, (UserMailer.with(id: 1).offer.message.subject if edited)]
end
check(:channel, 'class ChatChannel < ActionCable::Channel::Base', 'def ping = 1', 'def ping = 2; def pong = 3') do |edited|
  [action(ChatChannel, 'ping'), (action(ChatChannel, 'pong') if edited)]
end
check(:channel_concern, 'module Messaging; extend ActiveSupport::Concern', 'def ping = 1', 'def ping = 2; def pong = 3',
      NewsChannel: 'class NewsChannel < ActionCable::Channel::Base; include Messaging; end') do |edited|
  [action(NewsChannel, 'ping'), (action(NewsChannel, 'pong') if edited), NewsChannel.action_methods.include?('pong')]
end
check(:job, 'class ImportJob < ActiveJob::Base', 'def perform = 1', 'def perform = amount; def amount = 2') { ImportJob.perform_now }
check(:job_concern, 'module Billing; extend ActiveSupport::Concern', 'def run = 1', 'def run = fee; def fee = 2',
      PaymentJob: 'class PaymentJob < ActiveJob::Base; include Billing; def perform = run; end') { PaymentJob.perform_now }
check(:helper, 'module PriceHelper', 'def total = 1', 'def total = subtotal; def subtotal = 2',
      StoreController: 'class StoreController < ActionController::Base; helper PriceHelper; end') do
  StoreController.render(inline: '<%= total %>')
end
check(:mailbox, 'class RepliesMailbox < ActionMailbox::Base', 'def process = 1',
      'def process = reply; def reply = 2') { RepliesMailbox.new(nil).process }
check(:current, 'class RequestContext < ActiveSupport::CurrentAttributes', 'def fee = 1', 'def fee = 2; def total = 3') do |edited|
  [RequestContext.fee, (RequestContext.total if edited)]
end
check(:controller, 'module ControllerActions; extend ActiveSupport::Concern', 'def original = 1', 'def original = 2; def extra = 3',
      AuditController: 'class AuditController < ActionController::Base; include ControllerActions; end') do
  [AuditController.new.original, AuditController.action_methods.include?('extra')]
end
check(:subscriber, 'module MetricEvents; extend ActiveSupport::Concern', 'def opened(event) = event.payload[:result] << 1',
      'def opened(event) = event.payload[:result] << 2; def closed(event) = event.payload[:result] << 3',
      Metrics: 'class Metrics < ActiveSupport::Subscriber; include MetricEvents; end') do
  unless @metrics.equal?(Metrics)
    @metrics&.detach_from(:audit)
    @metrics = Metrics
    Metrics.attach_to(:audit, inherit_all: true)
  end
  %w[opened closed].map do |event|
    payload = { result: [] }
    ActiveSupport::Notifications.instrument("#{event}.audit", payload)
    payload[:result]
  end
end
check(:alias, 'module PricingRules; extend ActiveSupport::Concern', 'def total = 2', 'def total = 3',
      Retail: 'class Retail; include PricingRules; alias_method :price, :total; end') { [Retail.new.total, Retail.new.price] }
check(:cached_result, 'module BillingRates; extend ActiveSupport::Concern', 'class_methods do; def rate = 12; end',
      'class_methods do; def rate = 20; end', Bill: 'class Bill; include BillingRates; RATE = rate; end') { [Bill.rate, Bill::RATE] }
check(:private, 'module Amounts; extend ActiveSupport::Concern', 'def total = 2', 'def total = 3',
      Amount: 'class Amount; include Amounts; private :total; end') { [Amount.new.send(:total), Amount.new.respond_to?(:total)] }

check(:singleton, 'class Charges', 'class << self; def total = fee; private; def fee = 1; end',
      'class << self; def total = fee(3); private; def fee(tax) = tax + 1; end') do
  [Charges.total, Charges.respond_to?(:fee), Charges.method(:total).source_location.last]
end
check(:singleton_other, 'class Prices; HELPER = Object.new', 'class << HELPER; def total = 1; end',
      'class << HELPER; def total = 2; end') { Prices::HELPER.total }
check(:mixin, 'class Price; include Taxable', 'def total = tax + 1', 'def total = tax + 2',
      Taxable: 'module Taxable; def tax = 3; end') { Price.new.total }
check(:concern_host, 'class Shipment; include Discounted', 'def price = discount + 10', 'def price = discount + 20',
      Discounted: 'module Discounted; extend ActiveSupport::Concern; def discount = 1; end') { Shipment.new.price }
check(:unsafe_setup, 'class Checkout; def amount = 1; include SaveAmount', 'def total = amount', 'def total = amount + 2',
      SaveAmount: 'module SaveAmount; def self.included(host) = host.alias_method(:fee, :amount); end') { Checkout.new.total }
check(:included_model, 'module Stamped; extend ActiveSupport::Concern; included { before_save :stamp }',
      'def stamp = self.title += "a"', 'def stamp = self.title += "b"',
      Stamp: 'class Stamp < ActiveRecord::Base; self.table_name = "parcels"; include Stamped; end') do
  Stamp.create!(title: 'start').title
end
check(:included_controller, 'module Tracking; extend ActiveSupport::Concern; included { before_action :stamp }',
      'def stamp = @stamps = "a"', 'def stamp = @stamps = "b"',
      PageController: 'class PageController < ActionController::Base; include Tracking; def show = render(plain: @stamps); end') do
  PageController.action(:show).call(Rack::MockRequest.env_for('/')).last.each.to_a
end
check(:changed_callback, 'module Validated; extend ActiveSupport::Concern',
      'included { validate :check }; def check = nil; def invalid = errors.add(:base, :invalid)',
      'included { validate :invalid }; def check = nil; def invalid = errors.add(:base, :invalid)',
      Entry: 'class Entry < ActiveRecord::Base; self.table_name = "orders"; include Validated; end') { Entry.new.valid? }
check(:singleton_model, 'class Bundle < ActiveRecord::Base', 'class << self; def cost = 5; end',
      'class << self; def cost = 7; def total = cost * 2; end') { |edited| edited ? Bundle.total : Bundle.cost }

FrameworkApp.initialize!
db = ActiveRecord::Base.connection
%w[parcels receipts orders tickets passes customers suppliers tasks new_bins old_bins vehicles invoices depots boxes warehouses items].each do |table|
  db.create_table(table) do |t|
    t.string :title
    t.boolean :visible
    t.integer :priority
    t.integer :depot_id if table == 'boxes'
    t.string :code if table == 'customers'
  end
  db.execute("INSERT INTO #{table} (title, visible) VALUES ('#{table}', 1), ('#{table}', 0)")
end

events = []
Rails.application.reloader.after_class_unload { events << 'unload' }
ActiveSupport::Notifications.subscribe('patch.incrementally') { events << 'patch' }

results = @checks.map do |key, (target, code, probe)|
  initial = cycle { probe.call(false) }
  events.clear
  write(target, code)
  result = cycle { probe.call(true) }
  [key, [initial, result, events.dup]]
end
puts JSON.generate(results.to_h)
