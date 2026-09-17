# frozen_string_literal: true

module Incrementally
  class HardRefresh
    def self.requested?
      ActiveSupport::IsolatedExecutionState[self]
    end

    def initialize(app)
      @app = app
    end

    def call(headers)
      return @app.call(headers) unless navigation?(headers)

      begin
        ActiveSupport::IsolatedExecutionState[HardRefresh] = true
        @app.call(headers)
      ensure
        ActiveSupport::IsolatedExecutionState.delete(HardRefresh)
      end
    end

    private

    def navigation?(headers)
      return false unless headers['HTTP_SEC_FETCH_MODE'] == 'navigate' && headers['HTTP_SEC_FETCH_DEST'] == 'document'
      return false unless %w[none same-origin].include?(headers['HTTP_SEC_FETCH_SITE'])
      return false unless headers['HTTP_CACHE_CONTROL'].to_s.split(',').any? { |value| value.strip.casecmp?('no-cache') }

      request = ActionDispatch::Request.new(headers)
      request.get? && request.local?
    end
  end
end
