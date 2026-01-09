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
  config.incrementally.log = false if ARGV.first == 'silent'

  if ARGV.first == 'evented_tuned'
    config.incrementally.latency = 0.01
    config.incrementally.debounce = 0.03
  end

  config.incrementally.paths = ['app/models'] if ARGV.first == 'restricted'
  config.incrementally.paths = [] if ARGV.first == 'disabled'
  config.lookbook.component_paths = ['extras'] if defined?(Lookbook)
end

scans = 0
refreshes = 0

if ARGV.first.start_with?('evented')
  counter = TracePoint.new(:call) { scans += 1 }
  counter.enable(target: Incrementally::WatchSet.instance_method(:snapshot))
end

TestApp.initialize!

if ARGV.first == 'evented_manual'
  manual = Rails.application.reloaders.last.instance_variable_get(:@signal)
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

ActiveRecord::Base.connection.create_table(:products) { |table| table.string(:name) }
Product.create!(name: 'Tea')

client = Rack::MockRequest.new(Rails.application)
patches = []
notifications = []
unloads = 0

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
  patches.clear
  notifications.clear
  TestApp::LOG.truncate(0)
  TestApp::LOG.rewind

  begin
    if manual && line.start_with?('changes ')
      modified, added, removed = JSON.parse(line.delete_prefix('changes '))
      manual.changed(modified, added, removed)
      line = '/label'
    end

    if line.strip == 'wait_for_change'
      watcher = Rails.application.reloaders.last
      signal = watcher.instance_variable_get(:@signal) || watcher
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
    response = client.get(line.strip)
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start

    result = {
      status: response.status,
      body: JSON.parse(response.body),
      identity: Catalog::Label.object_id,
      elapsed: elapsed,
      extra_classes: response['X-Benchmark-Classes'].to_i,
      scans: scans,
      refreshes: refreshes,
      patches: patches,
      notifications: notifications,
      logs: TestApp::LOG.string.lines.grep(/\[Incrementally\]/).map(&:strip),
      unloads: unloads
    }
  rescue StandardError, ScriptError => error
    result = { error: error.class.name, message: error.message, trace: error.backtrace.first(5), unloads: unloads }
  end

  puts(JSON.generate(result))
end
