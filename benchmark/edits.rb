# frozen_string_literal: true

require_relative '../spec/support/application'

class EditBenchmark
  WARMUPS = 3
  POLLING = %w[rails incremental silent].freeze
  EVENTED = %w[rails incremental tuned].freeze

  def initialize(samples, size, loaded, output)
    @samples = samples
    @size = size
    @loaded = loaded
    @output = output
  end

  def run
    puts "#{@size} extra files, #{@loaded} used per request, #{@samples} samples per row after #{WARMUPS} warmups. Times in ms."
    puts format('%-14s %-13s %10s %10s %10s %10s %10s', 'Edit', 'Mode', 'Rack p50', 'Rack p95', 'Total p50', 'Total p95', 'Idle p50')

    %i[body arguments method class fallback].each { |edit| compare(edit, POLLING) }
    compare(:evented, EVENTED)
  end

  private

  def compare(edit, modes)
    apps = {}
    results = modes.to_h { |mode| [mode, []] }

    modes.each do |mode|
      apps[mode] = build(mode, edit)
      initial = apps[mode].request
      raise initial.inspect unless initial.fetch('status') == 200 && initial.fetch('unloads').zero?
    end

    sleep(0.5) if edit == :evented

    (@samples + WARMUPS).times do |index|
      marker = "edit-#{index}"

      responses = modes.rotate(index).map do |mode|
        row, body = measure(apps.fetch(mode), mode, edit, index, marker)
        results[mode] << row if index >= WARMUPS
        @output&.puts(JSON.generate(row))
        body
      end

      raise "Mismatched responses for #{edit} #{index}" unless responses.uniq.one?
    end

    results.each { |mode, rows| report(edit, mode, rows) }
  ensure
    apps&.each_value(&:close)
  end

  def build(mode, edit)
    Application.new(mode: mode, size: @size) do |root|
      settings = []
      settings << 'config.file_watcher = ActiveSupport::EventedFileUpdateChecker' if edit == :evented

      if mode == 'tuned'
        settings << 'config.incrementally.latency = 0.01'
        settings << 'config.incrementally.debounce = 0.01'
      end

      settings << load_classes if @loaded.positive?

      next if settings.empty?

      directory = File.join(root, 'config/environments')
      FileUtils.mkdir_p(directory)
      File.write(File.join(directory, 'development.rb'), "Rails.application.configure do\n#{settings.join("\n")}\nend\n")
    end
  end

  def load_classes
    <<~RUBY
      config.after_initialize do
        ActionController::API.before_action do
          #{@loaded}.times { |i| Object.const_get("Extra\#{i}", false) }
          response.set_header('X-Benchmark-Classes', '#{@loaded}')
        end
      end
    RUBY
  end

  def measure(app, mode, edit, index, marker)
    write_edit(app.root, edit, index, marker)
    saved = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = app.request(edit == :evented ? 'wait_for_change' : '/label')
    total = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - saved) * 1000
    idle = app.request

    verify(result, idle, mode, edit, index, marker)

    row = {
      edit: edit,
      mode: mode,
      index: index,
      warmup: index < WARMUPS,
      files: @size,
      loaded: @loaded,
      rack_ms: result.fetch('elapsed') * 1000,
      total_ms: total,
      idle_ms: idle.fetch('elapsed') * 1000,
      methods: result.fetch('patches').flatten,
      unloads: result.fetch('unloads'),
      logs: result.fetch('logs').size
    }

    [row, result.fetch('body')]
  end

  def write_edit(root, edit, index, marker)
    body = case edit
           when :body, :evented
             "def symbol = '#{marker}'"
           when :arguments
             "def symbol(code_#{index}: '#{marker}') = code_#{index}"
           when :method
             helpers = (0..index).map { |n| "def value_#{n} = 'edit-#{n}'" }
             "def symbol = value_#{index}\nprivate\n#{helpers.join("\n")}"
           when :class
             File.write(File.join(root, "extras/unit_#{index}.rb"), "class Unit#{index}; def self.code = '#{marker}'; end\n")
             "def symbol = Unit#{index}.code"
           when :fallback
             "CODE = '#{marker}'\ndef symbol = CODE"
           end

    File.write(File.join(root, 'extras/currency.rb'), "# frozen_string_literal: true\n\nclass Currency\n#{body}\nend\n")
  end

  def verify(result, idle, mode, edit, index, marker)
    reloads = mode == 'rails' || edit == :fallback

    [result, idle].each do |response|
      raise response.inspect unless response['status'] == 200 && response['body']['currency'] == marker
      raise response.inspect unless response.fetch('extra_classes') == @loaded
      raise response.inspect unless response['unloads'] == (reloads ? index + 1 : 0)
    end

    raise idle.inspect unless idle['notifications'].empty? && idle['body'] == result['body']
    raise result.inspect unless result['logs'].size == (%w[rails silent].include?(mode) ? 0 : 1)

    if reloads
      raise result.inspect unless result['patches'].empty?
      return if mode == 'rails'

      raise result.inspect unless result.fetch('notifications').first.fetch('reason') == 'unsupported_edit'
    else
      methods = edit == :method ? ['symbol', "value_#{index}"] : ['symbol']
      raise result.inspect unless result['patches'] == [methods]

      autoloads = result['notifications'].first.fetch('autoloads').values
      raise result.inspect unless autoloads == (edit == :class ? ["Unit#{index}"] : [])
    end
  end

  def report(edit, mode, rows)
    values = %i[rack_ms total_ms idle_ms].flat_map do |key|
      sorted = rows.map { |row| row.fetch(key) }.sort
      percentiles = key == :idle_ms ? [0.50] : [0.50, 0.95]
      percentiles.map { |fraction| sorted.fetch((sorted.size * fraction).ceil - 1) }
    end

    puts format('%-14s %-13s %10.2f %10.2f %10.2f %10.2f %10.2f', edit, mode, *values)
  end
end

samples = Integer(ARGV.fetch(0, 69))
size = Integer(ARGV.fetch(1, 1000))
loaded = Integer(ARGV.fetch(2, 0))

raise ArgumentError, 'Expected a positive sample count' unless samples.positive?
raise ArgumentError, 'Loaded classes must be between zero and the extra file count' unless loaded.between?(0, size)

output = File.open(ARGV[3], 'wx') if ARGV[3]

begin
  EditBenchmark.new(samples, size, loaded, output).run
ensure
  output&.close
end
