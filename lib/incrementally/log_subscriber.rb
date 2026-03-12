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
        payload = event.payload
        reason = payload.fetch(:reason).to_s.tr('_', ' ')
        paths = payload.fetch(:paths).map { |path| relative(path) }
        message = "[Incrementally] Full Rails reload (#{reason})"

        if payload[:path]
          path = relative(payload[:path])
          paths.delete(path)
          path = "#{path}:#{payload[:line]}" if payload[:line]
          path = "#{path} (previous version)" if payload[:previous]
          message = "#{message} #{path}"
        elsif paths.any?
          message = "#{message} #{paths.join(', ')}"
        end

        message = "#{message} — #{payload[:detail]}" if payload[:detail]
        message = "#{message} (also changed #{paths.join(', ')})" if payload[:path] && paths.any?
        message
      end
    end

    private

    def relative(path)
      path.delete_prefix("#{Rails.root}/")
    end
  end
end
