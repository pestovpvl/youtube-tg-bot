#!/usr/bin/env ruby
require 'dotenv/load'
require 'telegram/bot'
require_relative 'youtube_downloader'
require_relative 'messenger'
require_relative 'locales'
require_relative 'file_worker'

TOKEN = ENV['TELEGRAM_TOKEN'] or abort 'Set TELEGRAM_TOKEN in .env'
PROXY = ENV['TG_PROXY']

Telegram::Bot::Client.run(TOKEN, proxy: PROXY) do |bot|
  # determine bot username for sharing link
  me = bot.api.get_me
  bot_username = me.username
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)
    text = message.text.to_s.strip
    next if text.empty?

    

    if text =~ %r{https?://}
      chat_id = message.chat.id
      bot.api.send_message(chat_id:, text: t(message, :received))
      downloader = YouTubeDownloader.new(bot, chat_id)
      
      messenger  = Messenger.new
      urls = downloader.urls_from(text)
      if urls.empty?
        bot.api.send_message(chat_id:, text: t(message, :failed))
        next
      end

      urls.each_with_index do |u, idx|
        bot.api.send_message(chat_id:, text: t(message, :processing, idx + 1, urls.size, u))
        files = downloader.download_mp3(u)
        next if files.nil?
        bot.api.send_message(chat_id: message.chat.id, text: t(message, :start))
        files.each do |f|
          begin
            prepared_files = FileWorker.new(f, bot, chat_id, message).process
            
            prepared_files.each do |prepared_file|
              unless File.exist?(prepared_file)
                warn "Prepared file missing, skip send: #{prepared_file}"
                next
              end
              messenger.send_audio(bot.api, chat_id, prepared_file, message)
            end
          ensure
            # remove the directory.
            begin 
              FileUtils.remove_entry f.split("/")[0...2].join("/") + "/"
            rescue => e 
              puts "Dir doesn't exits"
            end
          end
        end
      end

      bot.api.send_message(chat_id:, text: t(message, :done))
      kb = [[
        Telegram::Bot::Types::InlineKeyboardButton.new(text: "#{t(message, :text_share_btn)}", switch_inline_query: t(message, :shared_text))
      ]]
      markup = Telegram::Bot::Types::InlineKeyboardMarkup.new(inline_keyboard: kb)
      bot.api.send_message(chat_id: message.chat.id, text: t(message, :share_action_text), reply_markup: markup)
    else
      bot.api.send_message(chat_id: message.chat.id, text: t(message, :start))
    end
  end
end
