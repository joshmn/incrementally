# frozen_string_literal: true

require 'timeout'

class Overlap
  def initialize(client)
    @client = client
  end

  def run
    reader = []
    writer = nil
    Rails.application.executor.wrap do
      reader << observe
      writer = Thread.new { @client.get('/label') }
      wait_for_reload(writer)
      reader << observe
    end
    { reader: reader, writer: JSON.parse(writer.value.body) }
  end

  private

  def observe
    [Catalog::Label.kind, Currency.new.symbol]
  end

  def wait_for_reload(writer)
    Timeout.timeout(5) do
      while writer.alive?
        waiting = ActiveSupport::Dependencies.interlock.raw_state do |threads|
          threads.dig(writer, :sleeper) == :start_exclusive
        end
        return if waiting

        Thread.pass
      end
      raise 'Writer finished while application code was running'
    end
  end
end
