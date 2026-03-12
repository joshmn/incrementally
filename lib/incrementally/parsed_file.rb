# frozen_string_literal: true

module Incrementally
  class ParsedFile
    HEADER_TOKENS = %i[COMMENT IGNORED_NEWLINE NEWLINE EMBDOC_BEGIN EMBDOC_LINE EMBDOC_END].freeze

    attr_reader :directive, :statements

    def initialize(text)
      source = text.dup.force_encoding(Encoding::UTF_8)
      raise Unsupported, 'The file is not valid UTF-8' unless source.valid_encoding?

      result = Prism.parse_lex(source)
      program, tokens = result.value
      @statements = program.statements

      check_header(result, tokens)
      raise Unsupported.new('Ruby syntax error', line: result.errors.first.location.start_line) unless result.success?
      raise Unsupported, 'The file contains an __END__ section' if result.data_loc

      heredoc = tokens.find { |token, _| token.type == :HEREDOC_START }
      raise Unsupported.new('The file contains a heredoc', line: heredoc.first.location.start_line) if heredoc
    end

    private

    def check_header(result, tokens)
      first_token = tokens.find { |token, _| !HEADER_TOKENS.include?(token.type) }
      header_end = first_token.first.location.start_offset

      result.comments.each do |comment|
        break if comment.location.start_offset >= header_end

        if comment.location.slice.strip == '# incrementally: off'
          raise OptedOut.new('# incrementally: off', line: comment.location.start_line)
        end
      end

      result.magic_comments.each do |comment|
        key = comment.key.downcase.tr('-', '_')
        line = comment.key_loc.start_line
        if %w[coding encoding shareable_constant_value].include?(key)
          raise Unsupported.new("The #{key} directive requires a full reload", line: line)
        end

        next unless key == 'frozen_string_literal' && comment.key_loc.start_offset < header_end

        if directive || comment.key != key || !%w[true false].include?(comment.value)
          raise Unsupported.new('Ambiguous frozen_string_literal directive', line: line)
        end

        @directive = comment.value
      end
    end
  end
end
