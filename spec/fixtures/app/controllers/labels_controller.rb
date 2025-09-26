# frozen_string_literal: true

class LabelsController < ActionController::API
  def show
    product = Product.first
    label = Catalog::Label.new(product)

    render json: {
      text: label.call,
      kind: Catalog::Label.kind,
      currency: Currency.new.symbol,
      valid: product.valid?,
      private: !label.respond_to?(:price),
      frozen: Catalog::Label.kind.frozen?
    }
  end
end
