# frozen_string_literal: true

class Product < ActiveRecord::Base
  validates :name, presence: true
end
