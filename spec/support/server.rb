# frozen_string_literal: true

require 'bundler/setup'
require 'rails'
require 'action_controller/railtie'
require 'active_record/railtie'
require 'rack/mock'
require 'json'
require 'stringio'
require File.expand_path('overlap', __dir__)
require 'incrementally' unless ARGV.first == 'rails'

require 'lookbook' if ARGV.first.start_with?('lookbook')
require 'incrementally/integrations/lookbook' if ARGV.first == 'lookbook_enabled'

class TestApp < Rails::Application
  config.root = Dir.pwd
  config.load_defaults(Rails.gem_version.segments.first(2).join('.'))
  config.autoload_paths << config.root.join('extras')
  config.eager_load = false
  config.enable_reloading = true
  config.hosts.clear
  LOG = StringIO.new
  config.logger = Logger.new(LOG)
  config.action_dispatch.show_exceptions = :none
  config.active_support.deprecation = :raise

  config.file_watcher = ActiveSupport::EventedFileUpdateChecker if ARGV.first.start_with?('evented')
  config.file_watcher = Class.new(ActiveSupport::FileUpdateChecker) if ARGV.first == 'custom'
  config.reload_classes_only_on_change = false if ARGV.first == 'always'
  config.incrementally.log = false if ARGV.first == 'silent'
  config.incrementally.shortcut = true if ARGV.first == 'shortcut'

  if %w[evented_tuned evented_eager].include?(ARGV.first)
    config.incrementally.eager_reload = true if ARGV.first == 'evented_eager'
    config.incrementally.latency = 0.01
    config.incrementally.debounce = 0.03
  end

  config.incrementally.paths = ['app/models'] if ARGV.first == 'restricted'
  config.incrementally.paths = [] if ARGV.first == 'disabled'
  config.lookbook.component_paths = ['extras'] if defined?(Lookbook)
end

configured_watcher = TestApp.config.file_watcher
scans = 0
refreshes = 0

if ARGV.first.start_with?('evented')
  counter = TracePoint.new(:call) { scans += 1 }
  counter.enable(target: Incrementally::WatchSet.instance_method(:snapshot))
end

TestApp.initialize!

code_reloader = Rails.application.reloaders.find do |reloader|
  defined?(Incrementally::CodeReloader) && reloader.is_a?(Incrementally::CodeReloader)
end

if ARGV.first == 'evented_manual'
  manual = code_reloader.watcher
  manual.stop
end

if defined?(Lookbook)
  preview = Lookbook::Engine.reloaders.reloaders.find { |watcher| watcher.name == :previews }
  parser_calls = TracePoint.new(:call) { refreshes += 1 }
  parser_calls.enable(target: Lookbook::Engine.parser.method(:parse))
end

if ARGV.first == 'shared'
  file = Rails.root.join('extras/currency.rb').to_s
  watcher = ActiveSupport::FileUpdateChecker.new([file]) { refreshes += 1 }
  Rails.application.reloaders << watcher
  Rails.application.reloader.to_run { watcher.execute_if_updated }
end

ActiveRecord::Base.connection.create_table(:products) do |table|
  table.string :name
  table.integer :parent_id
  table.integer :status, default: 0
end

Product.create!(name: 'Tea')

client = Rack::MockRequest.new(Rails.application)
patches = []
notifications = []
unloads = 0
prepares = 0

Rails.application.reloader.to_prepare { prepares += 1 }

Rails.application.reloader.after_class_unload { unloads += 1 }
ActiveSupport::Notifications.subscribe('patch.incrementally') do |event|
  patches << event.payload.fetch(:methods)
  notifications << event.payload
end

ActiveSupport::Notifications.subscribe('fallback.incrementally') do |event|
  notifications << event.payload
end

$stdout.sync = true
puts(JSON.generate(ready: true, version: Rails.version))

while (line = $stdin.gets)
  if line.strip == 'background_logs'
    puts(JSON.generate(TestApp::LOG.string.lines.grep(/\[Incrementally\]/).map(&:strip)))
    next
  end

  patches.clear
  notifications.clear
  TestApp::LOG.truncate(0)
  TestApp::LOG.rewind

  begin
    case line.strip
    when 'busy'
      Rails.application.executor.wrap do
        FileUtils.touch('reading')
        Timeout.timeout(6) do
          loop do
            waiting = ActiveSupport::Dependencies.interlock.raw_state do |threads|
              threads.any? { |thread, state| thread.name == 'incrementally' && state[:sleeper] == :start_exclusive }
            end
            break if waiting

            sleep(0.005)
          end
        end
        puts(JSON.generate(currency: Currency.new.symbol, prepares: prepares))
      end
      next
    when 'state'
      Rails.application.executor.wrap do
        puts(JSON.generate(currency: Currency.new.symbol, prepares: prepares, unloads: unloads))
      end
      next
    when 'probe'
      puts(JSON.generate(
        updated: Array.new(2) { code_reloader.updated? },
        changes: code_reloader.watcher.changes,
        currency: Currency.new.symbol,
        notifications: notifications,
        unloads: unloads
      ))
      next
    when 'configuration'
      puts(JSON.generate(
        restored: Rails.application.config.file_watcher.equal?(configured_watcher),
        incremental: !code_reloader.nil?,
        check: Rails.application.reloader.check.is_a?(Incrementally::ReloadCheck)
      ))
      next
    when 'together'
      threads = Array.new(4) { Thread.new { JSON.parse(client.get('/label').body).fetch('currency') } }
      puts(JSON.generate(bodies: threads.map(&:value), unloads: unloads, patches: patches))
      next
    when 'inside'
      bodies = []
      Rails.application.reloader.wrap do
        thread = Thread.new { JSON.parse(client.get('/label').body).fetch('currency') }
        bodies << ActiveSupport::Dependencies.interlock.permit_concurrent_loads { thread.value }
      end
      puts(JSON.generate(bodies: bodies, unloads: unloads))
      next
    when 'reload!'
      Rails.application.reloader.reload!
      line = '/label'
    when 'wrap'
      currency = Rails.application.reloader.wrap { Currency.new.symbol }
      puts(JSON.generate(currency: currency, patches: patches, unloads: unloads, prepares: prepares))
      next
    end

    if manual && line.start_with?('changes ')
      modified, added, removed = JSON.parse(line.delete_prefix('changes '))
      manual.changed(modified, added, removed)
      line = '/label'
    end

    if line.strip == 'wait_for_change'
      signal = code_reloader || Rails.application.reloaders.to_a.last
      raise 'Expected an evented file watcher' unless Rails.application.config.file_watcher == ActiveSupport::EventedFileUpdateChecker

      Timeout.timeout(6) { sleep(0.001) until signal.updated? }
      line = '/label'
    end

    if line.strip == 'wait_for_preview'
      Timeout.timeout(6) { sleep(0.01) until preview.updated? && preview.last_changes }
      line = '/label'
    end

    if line.strip == 'overlap'
      puts(JSON.generate(Overlap.new(client).run.merge(patches: patches)))
      next
    end

    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    if line.start_with?('browser ')
      verb, path, headers = JSON.parse(line.delete_prefix('browser '))
      response = client.request(verb, path, headers)
    else
      response = client.get(line.strip)
    end
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start

    result = {
      status: response.status,
      body: response.media_type == 'application/json' ? JSON.parse(response.body) : response.body,
      identity: Catalog::Label.object_id,
      elapsed: elapsed,
      extra_classes: response['X-Benchmark-Classes'].to_i,
      scans: scans,
      refreshes: refreshes,
      patches: patches,
      notifications: notifications,
      logs: TestApp::LOG.string.lines.grep(/\[Incrementally\]/).map(&:strip),
      prepares: prepares,
      unloads: unloads
    }
  rescue StandardError, ScriptError => error
    result = { error: error.class.name, message: error.message, trace: error.backtrace.first(5), unloads: unloads }
  end

  puts(JSON.generate(result))
end
