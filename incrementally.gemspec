# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name                  = 'incrementally'
  spec.version               = '0.1.0'
  spec.authors               = ['Josh']
  spec.summary               = 'Change a Ruby method in development without reloading your entire Rails app'
  spec.required_ruby_version = '>= 3.4'

  spec.files = Dir['lib/**/*.rb', 'lib/incrementally/shortcut.js', 'README.md', 'INTERNALS.md', 'LIMITATIONS.md', 'benchmark/real-apps.md']

  spec.add_dependency 'prism', '>= 1.4', '< 3'
  spec.add_dependency 'railties', '>= 7.2.2.1', '< 8.2'
end
