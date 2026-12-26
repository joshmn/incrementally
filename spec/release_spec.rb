# frozen_string_literal: true

require 'open3'

RSpec.describe 'bin/release' do
  def preview(*args)
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, 'lib/incrementally'))
      FileUtils.cp_r(File.expand_path('../bin', __dir__), root)
      file = File.join(root, 'lib/incrementally/version.rb')
      original = "module Incrementally\n  VERSION = '1.2.3'\nend\n"
      File.write(file, original)

      output, status = Open3.capture2e(RbConfig.ruby, 'bin/release', '--dry-run', *args, chdir: root)
      [status.success?, output, File.read(file) == original]
    end
  end

  it 'uses the current version for the first release' do
    expect(preview).to match([true, include('pkg/incrementally-1.2.3.gem', 'tag v1.2.3'), true])
  end

  { 'patch' => '1.2.4', 'minor' => '1.3.0', 'major' => '2.0.0', '2.0.0.rc1' => '2.0.0.rc1' }.each do |arg, version|
    it "previews #{arg} without changing the version file" do
      expect(preview(arg)).to match([true, include("pkg/incrementally-#{version}.gem", "tag v#{version}"), true])
    end
  end

  it 'rejects a downgrade' do
    expect(preview('1.2.2')).to match([false, include('1.2.3'), true])
  end

  it 'rejects an invalid version' do
    expect(preview('latest')).to match([false, include('Usage'), true])
  end
end
