# frozen_string_literal: true

RSpec.describe Incrementally::WatchSet do
  around do |example|
    Dir.mktmpdir do |root|
      @root = File.realpath(root)
      FileUtils.mkdir_p(File.join(@root, 'app/models'))
      write('app/cart.rb')
      age
      example.run
    end
  end

  let(:set) { described_class.new(files: [], directories: { File.join(@root, 'app') => %w[rb], File.join(@root, 'later') => %w[rb] }) }

  def write(name, text = 'one')
    path = File.join(@root, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
    path
  end

  def age
    Dir.glob(File.join(@root, '**/')).each { |folder| File.utime(Time.now - 60, Time.now - 60, folder) }
  end

  def drain
    expect(set.updated?).to be(true)
    set.drain
  end

  it 'reads the list of files again only after a folder changes' do
    set
    listings = 0
    trace = TracePoint.new(:call) { listings += 1 }
    trace.enable(target: described_class.instance_method(:list_files)) do
      3.times { expect(set.updated?).to be(false) }
      file = write('app/cart.rb', 'three')
      expect(drain).to eq(file => :modified)
      expect(listings).to eq(0)
      write('app/order.rb')
      drain
      expect(listings).to be_positive
    end
  end

  it 'notices files added, renamed and removed at any depth' do
    set
    added = write('app/models/deep/order.rb')
    expect(drain).to eq(added => :added)
    renamed = added.sub('order', 'invoice')
    File.rename(added, renamed)
    expect(drain).to eq(added => :removed, renamed => :added)
    FileUtils.rm_r(File.join(@root, 'app/models/deep'))
    expect(drain).to eq(renamed => :removed)
  end

  it 'notices a watched folder created later' do
    set
    file = write('later/order.rb')
    expect(drain).to eq(file => :added)
  end

  it 'notices a second file added right after the first' do
    set
    write('app/one.rb')
    drain
    second = write('app/two.rb')
    folder = File.dirname(second)
    File.utime(File.atime(folder), File.mtime(folder), folder)
    expect(drain).to eq(second => :added)
  end

  it 'ignores other kinds of files' do
    set
    write('app/notes.txt')
    expect(set.updated?).to be(false)
  end
end
