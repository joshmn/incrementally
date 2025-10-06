# frozen_string_literal: true

require File.expand_path('../spec/support/application', __dir__)

class ReloadBenchmark
  LABEL = 'app/models/catalog/label.rb'

  def initialize(size:, samples:)
    @size = size
    @samples = samples
  end

  def run
    apps = []
    %w[rails incremental].each { |mode| apps << Application.new(mode: mode, size: @size) }
    apps.each { |app| app.request }

    previous = '10 USD'
    times = Array.new(4) { [] }

    (@samples + 3).times do |index|
      price = "#{100 + index} USD"
      apps.each { |app| app.edit(LABEL, from: previous, to: price) }
      baseline, patched = apps.map(&:request)

      raise baseline.inspect unless baseline.fetch('body')['text'].end_with?(price)
      raise patched.inspect unless patched.fetch('body') == baseline['body'] && patched['patches'] == [['price']]
      raise 'Unexpected reload counts' unless baseline['unloads'] == index + 1 && patched['unloads'].zero?

      previous = price
      next if index < 3

      [baseline, patched, *apps.map(&:request)].each_with_index do |response, i|
        times[i] << response.fetch('elapsed') * 1000
      end
    end

    puts("#{@size} additional files, #{@samples} samples after 3 warmups")
    ['Rails edit', 'Incrementally edit', 'Rails idle', 'Incrementally idle'].zip(times).each do |label, values|
      puts(format('%-22s p50 %8.2f ms    p95 %8.2f ms', label, percentile(values, 50), percentile(values, 95)))
    end
  ensure
    apps.each(&:close)
  end

  private

  def percentile(values, percentile)
    values.sort.fetch((values.size * percentile / 100.0).ceil - 1)
  end
end

samples = Integer(ARGV.fetch(0, 30))
sizes = ARGV.drop(1).map { |value| Integer(value) }
sizes = [0, 1000] if sizes.empty?
sizes.each { |size| ReloadBenchmark.new(size: size, samples: samples).run }
