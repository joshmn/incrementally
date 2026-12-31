# frozen_string_literal: true

require 'open3'

RSpec.describe 'Rails framework caches after an edit' do
  def exercise(mode)
    script = File.expand_path('../support/framework_app.rb', __dir__)
    Dir.mktmpdir do |root|
      output, errors, status = Open3.capture3(RbConfig.ruby, script, mode, chdir: root)
      raise errors unless status.success?

      JSON.parse(output)
    end
  end

  it 'returns the same values as a fresh Rails load and takes the expected path' do
    reference = exercise('rails')
    candidate = exercise('incremental')
    fallback = %w[scope table table_helper external_table type model_name prefix sti current subscriber alias cached_result
                  channel changed_callback singleton_other table_assignment stored_fee constant_cache constant_store
                  class_cache macro concern_macro included_macro computed_option module_function self_alias wrapped
                  stashed stashed_elsewhere prepended constant_map_source]

    expect(reference.size).to eq(71)
    expect(candidate.keys).to eq(reference.keys)
    reference.each do |name, (before, after, events)|
      aggregate_failures(name) do
        expect(events).to eq(['unload'])
        expect(before).not_to eq(after)
        expect(candidate.fetch(name)).to eq([before, after, [fallback.include?(name) ? 'unload' : 'patch']])
      end
    end
  end
end
