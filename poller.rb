#!/usr/bin/env ruby
require_relative 'bot'

# Use long polling instead of webhooks to receive updates
token = ENV.fetch('TELEGRAM_TOKEN')
Telegram::Bot::Client.run(token) do |bot|
  # Ensure no webhook is set, so getUpdates works
  begin
    bot.api.deleteWebhook
    warn 'Deleted existing webhook; entering polling mode.'
  rescue StandardError => e
    warn "Could not delete webhook: #{e.message}"
  end

  bot.listen do |message|
    # Process only text messages
    next unless message.is_a?(Telegram::Bot::Types::Message) && message.text

    text = message.text.strip
    chat_id = message.chat.id
    # Check for YouTube video or playlist link
    if text.match?(%r{^(https?://)?(www\.)?(youtube\.com/watch\?v=|youtu\.be/)[\w-]+}) || text.include?('playlist?list=')
      DownloadWorker.perform_async(text, chat_id)
    else
      bot.api.send_message(chat_id: chat_id,
                            text: 'Пожалуйста, отправьте ссылку на видео или плейлист YouTube.')
    end
  end
end