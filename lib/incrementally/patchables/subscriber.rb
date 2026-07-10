# frozen_string_literal: true

module Incrementally
  module Patchables
    module Subscriber
      def self.check_addition!(owner, name, visibility)
        return unless visibility == :public && owner.instance_of?(Module)
        return unless ActiveSupport::Subscriber.subscribers.any? { |subscriber| subscriber.is_a?(owner) }

        raise Unsupported, "An attached subscriber may need to register #{name}"
      end
    end
  end
end
