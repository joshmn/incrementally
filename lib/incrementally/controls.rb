# frozen_string_literal: true

require 'fileutils'

module Incrementally
  class Controls
    def initialize(root)
      @directory = File.join(root, 'tmp/incrementally')
      @once = File.join(@directory, 'once')
      @off = File.join(@directory, 'off')
      @disabled = disabled?
    end

    def request
      FileUtils.mkdir_p(@directory)
      FileUtils.touch(@once)
    end

    def toggle
      if disabled?
        File.delete(@off)
      else
        FileUtils.mkdir_p(@directory)
        FileUtils.touch(@off)
      end
    end

    def disabled?
      File.file?(@off)
    end

    def requested?
      File.file?(@once)
    end

    def changed?
      requested? || disabled? != @disabled
    end

    def reason(changed)
      was_disabled = @disabled
      @disabled = disabled?
      @pending = stamp
      return :manual_reload if @pending
      return :disabled if @disabled && (changed || !was_disabled)
    end

    def complete
      File.delete(@once) if @pending && @pending == stamp
    rescue Errno::ENOENT
      nil
    ensure
      @pending = nil
    end

    private

    def stamp
      return unless requested?

      file = File.stat(@once)
      [file.ino, file.mtime]
    rescue Errno::ENOENT
      nil
    end
  end
end
