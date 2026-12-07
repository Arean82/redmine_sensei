# frozen_string_literal: true

module RedmineSensei
  # Pulls the value of the "answer" string out of the JSON object the model is
  # still writing, so the panel can show the text as it arrives instead of waiting
  # for the whole object.
  #
  # Streaming the raw reply would show the caller JSON scaffolding (`{"answer":
  # "`), which is not an answer. So the extractor walks the characters once and
  # emits only what belongs to the answer string, decoding escapes as it goes.
  # `JsonReader` still parses the finished body, so this is presentation only: a
  # wrong guess costs a shorter live preview, never a wrong stored answer.
  #
  # Deterministic character scanning: no regular expressions.
  class AnswerExtractor
    KEY = '"answer"'
    HEX = '0123456789abcdefABCDEF'

    def initialize(&block)
      @on_text = block
      @state = :key
      @tail = +''
      @saw_colon = false
      @escape = false
      @hex = nil
    end

    # Accepts one streamed chunk. Returns nothing; visible text arrives through
    # the block given to `new`.
    def feed(chunk)
      chunk.to_s.each_char { |char| step(char) }
      nil
    end

    private

    def step(char)
      case @state
      when :key then key_step(char)
      when :colon then colon_step(char)
      when :text then text_step(char)
      end
    end

    def key_step(char)
      @tail << char
      # Only the last few characters can still complete the key, so the buffer
      # never grows with the reply.
      @tail = @tail[(@tail.length - KEY.length)..] if @tail.length > KEY.length
      return unless @tail.end_with?(KEY)

      @state = :colon
      @tail = +''
    end

    # Between the key and its value there is a colon, whitespace, then a quote.
    # Anything else means the value is not a string (`null`, a number) and there is
    # nothing worth previewing.
    def colon_step(char)
      if char == '"'
        @state = @saw_colon ? :text : :done
      elsif char == ':'
        @saw_colon = true
      elsif !char.strip.empty?
        @state = :done
      end
    end

    def text_step(char)
      if @hex
        hex_step(char)
      elsif @escape
        escape_step(char)
      elsif char == '\\'
        @escape = true
      elsif char == '"'
        @state = :done
      else
        emit(char)
      end
    end

    def escape_step(char)
      @escape = false
      case char
      when 'n' then emit("\n")
      when 't' then emit("\t")
      when 'r' then emit("\r")
      when 'b' then emit("\b")
      when 'f' then emit("\f")
      when 'u' then @hex = +''
      else emit(char)
      end
    end

    def hex_step(char)
      unless HEX.include?(char)
        @hex = nil
        return
      end

      @hex << char
      return unless @hex.length == 4

      code = @hex.to_i(16)
      @hex = nil
      emit(utf8(code))
    end

    def utf8(code)
      [code].pack('U')
    rescue RangeError
      ''
    end

    def emit(text)
      return if text.nil? || text.empty?

      @on_text&.call(text)
    end
  end
end
