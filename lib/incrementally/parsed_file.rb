# frozen_string_literal: true

module Incrementally
  class ParsedFile
    HEADER_TOKENS = %i[COMMENT IGNORED_NEWLINE NEWLINE EMBDOC_BEGIN EMBDOC_LINE EMBDOC_END].freeze

    attr_reader :directive, :statements, :heredocs

    def initialize(text)
      source = text.dup.force_encoding(Encoding::UTF_8)
      raise Unsupported, 'The file is not valid UTF-8' unless source.valid_encoding?

      result = Prism.parse_lex(source)
      program, tokens = result.value
      @source = source
      @comments = result.comments
      @statements = program.statements

      check_header(result, tokens)
      unless result.success?
        incomplete = result.respond_to?(:continuable?) && result.continuable?
        detail = incomplete ? 'Incomplete Ruby source' : 'Ruby syntax error'
        raise Unsupported.new(detail, line: result.errors.first.location.start_line)
      end

      raise Unsupported, 'The file contains an __END__ section' if result.data_loc

      @heredocs = []
      starts = []
      tokens.each do |token, _|
        case token.type
        when :HEREDOC_START
          starts << token.location
        when :HEREDOC_END
          @heredocs << starts.pop.join(token.location)
        end
      end
    end

    def same_code?(other)
      directive == other.directive && code == other.code
    end

    protected

    def code
      @code ||= begin
        position = 0
        kept = @comments.map(&:location).sort_by(&:start_offset).map do |location|
          before = @source.byteslice(position...location.start_offset)
          position = location.end_offset
          "#{before.sub(/[ \t]+\z/, '')}#{"\n" * location.slice.count("\n")}"
        end

        "#{kept.join}#{@source.byteslice(position..)}".rstrip
      end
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
