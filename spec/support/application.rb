# frozen_string_literal: true

require 'tmpdir'
require 'fileutils'
require 'json'
require 'timeout'
require 'rbconfig'

class Application
  attr_reader :root

  def initialize(mode:, size: 0)
    @root = File.realpath(Dir.mktmpdir('incrementally-'))
    FileUtils.cp_r(Dir[File.expand_path('../fixtures/*', __dir__)], root)

    size.times do |index|
      File.write(File.join(root, "extras/extra_#{index}.rb"), "class Extra#{index}\nend\n")
    end

    yield root if block_given?

    server = File.expand_path('server.rb', __dir__)
    @pipe = IO.popen([RbConfig.ruby, server, mode, chdir: root], 'r+')
    raise 'Rails failed to boot' unless read.fetch('ready')
  rescue StandardError
    close
    raise
  end

  def request(route = '/label')
    @pipe.puts(route)
    read
  end

  def edit(file, from:, to:)
    path = File.join(root, file)
    source = File.read(path)
    raise "Missing #{from.inspect} in #{file}" unless source.include?(from)

    File.write(path, source.sub(from) { to })
  end

  def close
    @pipe.close if @pipe && !@pipe.closed?
    FileUtils.remove_entry(root) if root && File.directory?(root)
  end

  private

  def read
    data = Timeout.timeout(20) { @pipe.readline }
    JSON.parse(data)
  rescue Timeout::Error
    Process.kill('KILL', @pipe.pid)
    raise
  end
end
