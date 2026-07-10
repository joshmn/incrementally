# frozen_string_literal: true

gem 'rake'
gem 'rspec-core', '~> 3.13'
gem 'rspec-expectations', '~> 3.13'
gem 'sqlite3', '~> 2.0'
gem 'listen', '~> 3.9'

group :test do
  gem 'actioncable', require: false
  gem 'actionmailbox', require: false
  gem 'actionmailer', require: false
  gem 'lookbook', '~> 2.3.11', require: false
end
