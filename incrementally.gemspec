# frozen_string_literal: true

require_relative 'lib/incrementally/version'

Gem::Specification.new do |spec|
  spec.name                  = 'incrementally'
  spec.version               = Incrementally::VERSION
  spec.authors               = ['Josh']
  spec.homepage              = 'https://github.com/joshmn/incrementally'
  spec.summary               = 'Incremental code reloading for Rails development: Reload only what changed and leave the rest alone.'
  spec.required_ruby_version = '>= 3.4'

  spec.metadata['source_code_uri'] = spec.homepage
  spec.metadata['allowed_push_host'] = 'https://rubygems.org'

  spec.files = Dir['lib/**/*.rb', 'lib/incrementally/shortcut.js', 'README.md', 'INTERNALS.md', 'LIMITATIONS.md', 'benchmark/real-apps.md']

  spec.add_dependency 'prism', '>= 1.4', '< 3'
  spec.add_dependency 'railties', '>= 7.2.2.1', '< 8.2'
end
