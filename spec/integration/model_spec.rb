# frozen_string_literal: true

RSpec.describe 'Editing an Active Record model' do
  let(:file) { 'app/models/product.rb' }

  def exercise(mode)
    app = Application.new(mode: mode) do |root|
      File.write(File.join(root, file), <<~RUBY)
        class Product < ActiveRecord::Base
          MAX_LENGTH = 10

          default_scope { order(:id) }
          belongs_to :parent, class_name: 'Product', optional: true
          has_many :children, -> { distinct }, class_name: 'Product', foreign_key: :parent_id
          accepts_nested_attributes_for :children
          delegate :name, to: :parent, prefix: true, allow_nil: true
          enum :status, { draft: 0, published: 1 }
          scope :listed, -> { where(status: :draft) }
          validates :name, presence: true, length: { maximum: MAX_LENGTH }
          validate :check_name
          before_save :stamp
          after_commit { record_commit }

          attr_reader :events

          def self.summary
            listed.count
          end

          private

          def check_name
            errors.add(:name, :invalid) if name == 'Milk'
          end

          def stamp
            @events = ['saved']
          end

          def record_commit
            @events << 'committed'
          end
        end
      RUBY

      File.write(File.join(root, 'app/controllers/labels_controller.rb'), <<~RUBY)
        class LabelsController < ActionController::Base
          def show
            product = Product.first
            product.save!
            child = product.children.build(name: 'Milk')

            render json: [product.events, child.parent_name, child.valid?, Product.all.summary]
          end
        end
      RUBY
    end

    results = [app.request]
    app.edit(file, from: "'committed'", to: "'updated'")
    app.edit(file, from: "'Milk'", to: "'Coffee'")
    app.edit(file, from: 'listed.count', to: 'listed.count * 2')
    results << app.request << app.request
    app.edit(file, from: 'where(status: :draft)', to: 'where(status: :published)')
    results << app.request
    app.edit(file, from: "'saved'", to: "'again'")
    results << app.request
    app.edit(file, from: '{ record_commit }', to: "{ @events << 'changed' }")
    results << app.request
    app.edit(file, from: "'again'", to: "'once'")
    results << app.request
  ensure
    app&.close
  end

  it 'matches Rails through method changes, a scope edit and another save' do
    rails = exercise('rails')
    results = exercise('incremental')

    expect(results.map { |response| response.fetch('body') }).to eq(rails.map { |response| response.fetch('body') })
    expect(results).to match([
      include('body' => [%w[saved committed], 'Tea', false, 1]),
      include('body' => [%w[saved updated], 'Tea', true, 2], 'patches' => [%w[summary check_name record_commit]], 'unloads' => 0),
      include('patches' => [], 'unloads' => 0),
      include('unloads' => 1, 'patches' => [], 'logs' => [include('The scope declaration changed')]),
      include('body' => [%w[again updated], 'Tea', true, 0], 'patches' => [['stamp']], 'unloads' => 1),
      include('body' => [%w[again changed], 'Tea', true, 0], 'patches' => [], 'unloads' => 2,
              'logs' => [include('The after_commit declaration changed')]),
      include('body' => [%w[once changed], 'Tea', true, 0], 'patches' => [['stamp']], 'unloads' => 2)
    ])
  end
end
