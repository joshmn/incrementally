# frozen_string_literal: true

module Incrementally
  class LogSubscriber < ActiveSupport::LogSubscriber
    def patch(event)
      info do
        payload = event.payload
        changes = payload.fetch(:changes).map do |path, methods|
          "Patched #{methods.join(', ')} (#{relative(path)})"
        end

        payload.fetch(:autoloads).each do |path, name|
          changes << "Registered #{name} for autoload (#{relative(path)})"
        end

        "[Incrementally] #{changes.join(', ')} in #{format('%.2f', payload[:duration_ms])}ms"
      end
    end

    def fallback(event)
      info do
        reason = event.payload.fetch(:reason).to_s.tr('_', ' ')
        paths = event.payload.fetch(:paths).map { |path| relative(path) }
        message = "[Incrementally] Full Rails reload (#{reason})"

        paths.empty? ? message : "#{message} #{paths.join(', ')}"
      end
    end

    private

    def relative(path)
      path.delete_prefix("#{Rails.root}/")
    end
  end
end
