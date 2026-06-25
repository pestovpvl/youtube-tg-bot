module MessageContentHelper
  module_function

  def incoming_text(message)
    [message_value(message, :text), message_value(message, :caption)]
      .find { |value| !value.to_s.strip.empty? }
      .to_s
      .strip
  end

  def text_preview(message, limit: 120)
    incoming_text(message)[0, limit]
  end

  def forwarded_text?(message)
    message.respond_to?(:forward_date) && !message.forward_date.nil?
  end

  def message_value(message, field)
    return nil unless message
    return message.public_send(field) if message.respond_to?(field)

    nil
  rescue
    nil
  end
end
