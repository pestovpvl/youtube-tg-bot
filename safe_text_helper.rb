module SafeTextHelper
  module_function

  def safe_text(value)
    text = value.to_s
    return text if text.encoding == Encoding::UTF_8 && text.valid_encoding?

    candidate = text.dup
    if candidate.encoding == Encoding::ASCII_8BIT || candidate.encoding == Encoding::BINARY
      candidate.force_encoding(Encoding::UTF_8)
      return candidate if candidate.valid_encoding?

      return candidate.scrub('?')
    end

    candidate.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: '?')
  rescue Encoding::UndefinedConversionError, Encoding::InvalidByteSequenceError
    text.to_s.dup.force_encoding(Encoding::UTF_8).scrub('?')
  end
end
