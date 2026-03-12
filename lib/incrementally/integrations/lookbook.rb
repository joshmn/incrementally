# frozen_string_literal: true

require 'incrementally'

module Incrementally
  module Integrations
    class Lookbook
      SUPPORTED_VERSIONS = Gem::Requirement.new('~> 2.3.11')

      def self.attach(app)
        return unless app.config.file_watcher == ActiveSupport::FileUpdateChecker
        return unless defined?(::Lookbook::Engine) && defined?(::Lookbook::VERSION)
        return unless SUPPORTED_VERSIONS.satisfied_by?(Gem::Version.new(::Lookbook::VERSION))
        return unless ::Lookbook::FileWatcher.evented?

        preview = app.reloaders.find do |checker|
          checker.instance_of?(::Lookbook::Reloaders::Reloader) && checker.name == :previews
        end

        return unless preview
        return unless preview.callback.source_location == ::Lookbook::Engine.method(:load_previews).source_location

        directories = ::Lookbook::PathUtils.normalize_paths(::Lookbook.config.component_paths)

        return if directories.empty?

        app.reloaders.delete(preview)
        new(preview, directories)
      end

      def initialize(preview, directories)
        @preview = preview
        @prefixes = directories.map { |directory| "#{directory}/" }
      end

      def updated?
        @preview.updated?
      end

      def prepare(paths)
        return unless updated?

        changes = @preview.last_changes
        raise Unsupported, 'Lookbook reported a change to its file list' unless changes && changes[:added] == [] && changes[:removed] == []

        modified = changes.fetch(:modified)
        raise Unsupported, 'Lookbook also needs to refresh other files' unless modified.any? && modified.all? { |file| component?(file) && paths.include?(file) }

        -> { refresh(changes) }
      end

      private

      def component?(file)
        file.start_with?(*@prefixes) && file.end_with?('.rb')
      end

      def refresh(changes)
        raise Unsupported, 'Lookbook received another change during the patch' unless @preview.last_changes.equal?(changes)

        @preview.execute_if_updated
      end
    end
  end
end

Incrementally::Railtie.config.incrementally.integrations << Incrementally::Integrations::Lookbook
