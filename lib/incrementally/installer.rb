# frozen_string_literal: true

module Incrementally
  class Installer
    FILE = 'config/environments/development.rb'

    def initialize(root)
      @path = root.join(FILE)
    end

    def install
      abort "Could not find #{FILE}." unless @path.file?

      source = @path.binread
      result = Prism.parse(source)
      abort "Fix the Ruby syntax in #{FILE} and try again." unless result.success?

      block = configure_block(result.value)
      settings = Railtie.default_settings.reject do |name, value|
        Railtie.config.incrementally[name] != value || configured?(result.value, name)
      end

      if settings.empty?
        puts 'Incrementally is already configured.'
        return
      end

      updated = insert_settings(source: source, block: block, settings: settings)
      abort "Could not safely add settings to #{FILE}. No changes made." unless Prism.parse_success?(updated)

      @path.binwrite(updated)
      puts "Added Incrementally settings to #{FILE}. Restart your Rails server."
    end

    private

    def insert_settings(source:, block:, settings:)
      lines = source.lines
      index = block.opening_loc.start_line
      indent = lines.fetch(index - 1)[/\A[ \t]*/] + '  '
      newline = source.include?("\r\n") ? "\r\n" : "\n"
      additions = settings.map { |name, value| "#{indent}config.incrementally.#{name} = #{value.inspect}#{newline}" }
      additions << newline if block.body && !lines[index].strip.empty?
      lines.insert(index, *additions).join
    end

    def configure_block(program)
      calls = program.statements.body.select do |node|
        node.is_a?(Prism::CallNode) && node.name == :configure && node.receiver&.slice == 'Rails.application' &&
          node.block.is_a?(Prism::BlockNode)
      end
      block = calls.first.block if calls.one?
      if block && !block.parameters
        first = block.body ? block.body.location : block.closing_loc
        return block if first.start_line > block.opening_loc.start_line
      end

      abort "Expected a single multiline Rails.application.configure block in #{FILE}. No changes made."
    end

    def configured?(program, name)
      writer = :"#{name}="
      program.breadth_first_search do |node|
        node in Prism::CallNode[receiver: Prism::CallNode[name: :incrementally], name: ^name | ^writer]
      end
    end
  end
end
