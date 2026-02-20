module TelegramUtils
  MAX_RETRY_AFTER = (ENV['MAX_RETRY_AFTER'] || 10).to_i

  def self.send_message_with_retry(api, chat_id, text, reply_markup: nil, max_retries: 1, sleep_on_retry: true)
    attempts = 0

    begin
      api.send_message(chat_id:, text:, reply_markup:)
      true
    rescue Telegram::Bot::Exceptions::ResponseError => e
      if e.error_code == 429
        retry_after = if e.respond_to?(:parameters)
          e.parameters&.[]('retry_after')
        else
          nil
        end
        retry_after = retry_after.to_i unless retry_after.nil?
        if retry_after && retry_after > 0 && retry_after <= MAX_RETRY_AFTER && attempts < max_retries && sleep_on_retry
          attempts += 1
          sleep retry_after
          retry
        end
      end
      warn "Telegram send_message failed (chat=#{chat_id}): #{e.class}: #{e.message}"
      false
    rescue => e
      warn "Telegram send_message failed (chat=#{chat_id}): #{e.class}: #{e.message}"
      false
    end
  end
end
