# frozen_string_literal: true

require 'rspec/core/rake_task'

RSpec::Core::RakeTask.new(:spec)
task default: :spec

desc 'Time the first request after a method change with and without Incrementally'
task :benchmark do
  ruby('benchmark/reload.rb')
end
