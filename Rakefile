# frozen_string_literal: true

require 'bundler/gem_tasks'
require 'rspec/core/rake_task'

RSpec::Core::RakeTask.new(:spec)
task default: :spec

desc 'Time the first request after a method change with and without Incrementally'
task :benchmark do
  ruby('benchmark/reload.rb')
end

namespace :benchmark do
  desc 'Compare edits, full reloads, logging and file watcher delays'
  task :edits do
    ruby('benchmark/edits.rb', '69', '1000', '250')
  end
end
