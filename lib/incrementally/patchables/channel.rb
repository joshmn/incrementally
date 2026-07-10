# frozen_string_literal: true

module Incrementally
  module Patchables
    module Channel
      def self.refresh(owner)
        return unless owner.instance_of?(Module)
        return unless defined?(ActionCable) && !ActionCable.autoload?(:Channel)
        return unless defined?(ActionCable::Channel) && !ActionCable::Channel.autoload?(:Base)
        return unless defined?(ActionCable::Channel::Base)

        ActionCable::Channel::Base.descendants.each do |channel|
          channel.send(:clear_action_methods!) if channel < owner
        end
      end
    end
  end
end
