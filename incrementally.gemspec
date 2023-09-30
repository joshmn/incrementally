# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name                  = 'incrementally'
  spec.version               = '0.1.0'
  spec.authors               = ['Josh']
  spec.summary               = 'Change a Ruby method without reloading the whole file'
  spec.required_ruby_version = '>= 3.2'

  spec.files = Dir['lib/**/*.rb', 'README.md']

  spec.add_dependency 'prism', '~> 0.13.0'
end
