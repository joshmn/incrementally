# frozen_string_literal: true

require 'tmpdir'

module Incrementally
  class ReloadBenchmark
    WARMUPS = 2

    def self.run(samples)
      abort 'Run this benchmark in development.' unless Rails.env.development?
      abort 'Pass a positive number of samples.' unless samples.match?(/\A[1-9]\d*\z/)
      controls = Controls.new(Rails.root)
      abort 'Incremental reloading is off. Run bin/rails incrementally:toggle first.' if controls.disabled?
      abort 'A full reload is pending. Make a request before benchmarking.' if controls.requested?

      puts "Timing #{samples} edits after #{WARMUPS} warmups per process. Avoid saving other files while this runs."
      rows = Dir.mktmpdir('incrementally-') do |dir|
        %w[Rails Incrementally].to_h do |mode|
          puts "Booting #{mode}..."
          success = system(RbConfig.ruby, __FILE__, mode, samples, dir, chdir: Rails.root)
          abort "Could not finish the #{mode} benchmark." unless success

          [mode, File.readlines(File.join(dir, mode)).map { |line| Float(line) }]
        end
      end

      puts
      puts 'Time from saving a temporary class to calling its updated method, including the file watcher.'
      puts format('%-16s %12s %12s %14s', '', 'Median', 'p95', 'No edit')
      rows.each do |mode, times|
        puts format('%-16s %9.2f ms %9.2f ms %11.2f ms', mode, *times)
      end

      difference = rows['Rails'].first - rows['Incrementally'].first
      puts format('Incrementally took %.2f ms %s per edit (median).', difference.abs, difference.negative? ? 'more' : 'less')
    end

    def initialize(mode, samples, dir)
      @mode = mode
      @samples = Integer(samples)
      @dir = File.realpath(dir)
      @file = File.join(@dir, 'incrementally_benchmark_probe.rb')
      @incremental = mode == 'Incrementally'
    end

    def run
      write('')
      boot
      previous, value = read
      abort 'Could not load the temporary class.' unless value == '' && previous.method(:value).source_location.first == @file
      sleep(0.5) if @evented

      edits = []
      idle = []
      (@samples + WARMUPS).times do |index|
        marker = 'x' * (index + 1)
        write(marker)
        started = now
        wait_for_change if @evented
        current, value = read
        elapsed = now - started
        abort 'Rails missed an edit.' unless value == marker
        if @incremental
          abort 'Expected a patch. Check the development log for a full reload.' unless current.equal?(previous)
        elsif current.equal?(previous)
          abort 'Expected a full Rails reload.'
        end

        started = now
        unchanged = read
        duration = now - started
        abort 'The class changed again without an edit.' unless unchanged == [current, marker]
        previous = current
        next if index < WARMUPS

        edits << elapsed
        idle << duration
      end

      result = [median(edits), edits.sort.fetch((@samples * 0.95).ceil - 1), median(idle)]
      File.write(File.join(@dir, @mode), result.join("\n"))
    end

    private

    def boot
      require File.expand_path('config/application')
      abort 'Run this benchmark in development.' unless Rails.env.development?

      @app = Rails.application
      @app.config.autoload_paths << @dir
      @app.config.before_initialize do |app|
        settings = app.config.incrementally
        abort 'Incrementally is disabled. Check config.incrementally.paths.' if settings.paths.empty?
        settings.eager_reload = false
        settings.paths = @incremental ? settings.paths + [@dir] : []
      end
      require File.expand_path('config/environment')

      checker = @app.config.file_watcher
      reloader = @app.reloaders.grep(CodeReloader).first
      unless RailsAdapter.supported?(checker) && @app.config.reloading_enabled? && @app.config.reload_classes_only_on_change
        abort 'Check your development file watcher and reloading settings.'
      end
      @evented = checker != ActiveSupport::FileUpdateChecker
      if @incremental
        abort 'Incrementally did not install its reloader.' unless reloader
        @watcher = reloader
      else
        abort 'Could not disable Incrementally for the Rails comparison.' if reloader
        @watcher = @app.reloaders.grep(checker).last
        abort 'Could not find the Rails file watcher.' unless @watcher
      end
    end

    def write(value)
      File.write(@file, "class IncrementallyBenchmarkProbe\n  def self.value = '#{value}'\nend\n")
    end

    def read
      @app.reloader.wrap { [IncrementallyBenchmarkProbe, IncrementallyBenchmarkProbe.value] }
    end

    def wait_for_change
      deadline = now + 10_000
      until @watcher.updated?
        abort 'Timed out waiting for the file watcher.' if now >= deadline
        sleep(0.001)
      end
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)
    end

    def median(values)
      sorted = values.sort
      (sorted[(@samples - 1) / 2] + sorted[@samples / 2]) / 2.0
    end
  end
end

Incrementally::ReloadBenchmark.new(*ARGV.shift(3)).run if $PROGRAM_NAME == __FILE__
