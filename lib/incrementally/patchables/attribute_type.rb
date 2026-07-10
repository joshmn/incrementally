# frozen_string_literal: true

module Incrementally
  module Patchables
    module AttributeType
      def self.check_addition!(owner, name, visibility)
        return unless %i[serialize serialize_cast_value].include?(name)
        return unless defined?(ActiveModel::Type::SerializeCastValue)
        return unless owner.instance_of?(Module) || owner < ActiveModel::Type::SerializeCastValue

        raise Unsupported, "Active Model may have already chosen a serializer before #{name} was added"
      end
    end
  end
end
