# frozen_string_literal: true

module Catalog
  class Label
    def initialize(product)
      @product = product
    end

    def call
      "#{PREFIX} #{@product.name} #{price}"
    end

    def self.kind
      'retail'
    end

    private

    def price
      '10 USD'
    end
  end
end
