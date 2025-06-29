#!/usr/bin/env ruby
require 'telegram/bot'

# Ensure the token is provided
token = ENV['TELEGRAM_TOKEN']
abort 'Error: TELEGRAM_TOKEN is not set' unless token && !token.empty?

Telegram::Bot::Client.run(token) do |bot|
  loop do
    begin
      bot.listen do |message|
        # TODO: Ваш код обработки сообщений здесь
      end
    rescue Telegram::Bot::Exceptions::ResponseError => e
      warn "Telegram API error: #{e.message}"
      sleep 10
      retry
    rescue StandardError => e
      warn "Unexpected error: #{e.class}: #{e.message}"
      sleep 10
      retry
    end
  end
end