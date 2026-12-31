# frozen_string_literal: true

module Incrementally
  module Views
    class << self
      def refreshable?(reloader)
        return false unless defined?(ActionView::CacheExpiry::ViewReloader)

        reloader.instance_of?(ActionView::CacheExpiry::ViewReloader) && !compiled_into_components?
      end

      def poll_directories(reloader)
        return unless defined?(ActionView::CacheExpiry::ViewReloader)
        return unless reloader.instance_of?(ActionView::CacheExpiry::ViewReloader)
        return unless reloader.instance_variable_get(:@watcher_class) == ActiveSupport::FileUpdateChecker

        reloader.instance_variable_set(:@watcher_class, Poller)
        reloader.instance_variable_set(:@watched_dirs, nil)
        reloader.instance_variable_set(:@watcher, nil)
      end

      private

      def compiled_into_components?
        return false unless defined?(::ViewComponent::Base)

        directories = ActionView::PathRegistry.all_file_system_resolvers.map { |resolver| "#{resolver.path}/" }
        ::ViewComponent::Base.descendants.any? { |component| component.identifier.to_s.start_with?(*directories) }
      end
    end
  end
end
