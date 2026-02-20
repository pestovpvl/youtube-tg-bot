#!/usr/bin/env ruby
require 'dotenv/load'
require 'telegram/bot'
require 'securerandom'
require 'fileutils'
require_relative 'youtube_downloader'
require_relative 'messenger'
require_relative 'locales'
require_relative 'file_worker'

TOKEN = ENV['TELEGRAM_TOKEN'] or abort 'Set TELEGRAM_TOKEN in .env'
PROXY = ENV['TG_PROXY']

downloads = {}
downloads_mutex = Mutex.new
MAX_CONCURRENT_DOWNLOADS = (ENV['MAX_CONCURRENT_DOWNLOADS'] || 3).to_i
Thread.report_on_exception = true

Telegram::Bot::Client.run(TOKEN, proxy: PROXY) do |bot|
  # determine bot username for sharing link
  me = bot.api.get_me
  bot_username = me.username
  bot.listen do |message|
    if message.is_a?(Telegram::Bot::Types::CallbackQuery)
      data = message.data.to_s
      if data.start_with?('stop:')
        job_id = data.split(':', 2)[1]
        chat_id = message.message&.chat&.id
        locale_message = message

        unless chat_id
          bot.api.answer_callback_query(callback_query_id: message.id)
          next
        end

        canceled = false
        downloads_mutex.synchronize do
          state = downloads[chat_id]
          if state && state[:job_id] == job_id && state[:user_id] == message.from&.id
            state[:cancel] = true
            canceled = true
          end
        end

        if canceled
          bot.api.answer_callback_query(
            callback_query_id: message.id,
            text: t(locale_message, :stopping),
            show_alert: false
          )
        else
          bot.api.answer_callback_query(
            callback_query_id: message.id,
            text: t(locale_message, :stop_not_found),
            show_alert: false
          )
        end
      else
        bot.api.answer_callback_query(callback_query_id: message.id)
      end
      next
    end

    next unless message.is_a?(Telegram::Bot::Types::Message)
    text = message.text.to_s.strip
    next if text.empty?

    

    if text =~ %r{https?://}
      chat_id = message.chat.id
      locale_message = message
      downloader = YouTubeDownloader.new(bot, chat_id)
      messenger  = Messenger.new

      job_id = SecureRandom.hex(6)
      active = false
      reserved = false
      has_stop_button = false
      user_id = message.from&.id
      downloads_mutex.synchronize do
        state = downloads[chat_id]
        active = !state.nil?
        if active
          has_stop_button = state[:has_stop_button] || false
        else
          active_count = downloads.size
          unless active_count >= MAX_CONCURRENT_DOWNLOADS
            downloads[chat_id] = { job_id:, cancel: false, has_stop_button: false, user_id: user_id }
            reserved = true
          end
        end
      end

      if active
        if has_stop_button
          bot.api.send_message(chat_id:, text: t(message, :already_downloading))
        else
          bot.api.send_message(chat_id:, text: t(message, :download_in_progress))
        end
        next
      end

      unless reserved
        bot.api.send_message(chat_id:, text: t(message, :server_busy, MAX_CONCURRENT_DOWNLOADS))
        next
      end

      begin
        urls = downloader.urls_from(text)
        if urls.empty?
          downloads_mutex.synchronize { downloads.delete(chat_id) }
          bot.api.send_message(chat_id:, text: t(locale_message, :failed))
          next
        end

        downloads_mutex.synchronize do
          state = downloads[chat_id]
          state[:has_stop_button] = urls.size > 1 if state
        end

        if downloader.playlist_truncated?
          bot.api.send_message(
            chat_id:,
            text: t(locale_message, :playlist_limited, YouTubeDownloader::MAX_PLAYLIST_ITEMS, downloader.playlist_raw_total)
          )
        end

        bot.api.send_message(chat_id:, text: t(locale_message, :received))

        if urls.size > 1
          kb = [[
            Telegram::Bot::Types::InlineKeyboardButton.new(
              text: t(locale_message, :stop_button),
              callback_data: "stop:#{job_id}"
            )
          ]]
          markup = Telegram::Bot::Types::InlineKeyboardMarkup.new(inline_keyboard: kb)
          bot.api.send_message(chat_id:, text: t(locale_message, :stop_ready), reply_markup: markup)
        end

        worker_message = locale_message
        Thread.new do
          canceled = lambda do
            downloads_mutex.synchronize do
              state = downloads[chat_id]
              state && state[:job_id] == job_id && state[:cancel]
            end
          end

          begin
            urls.each_with_index do |u, idx|
              break if canceled.call
              bot.api.send_message(chat_id:, text: t(locale_message, :processing, idx + 1, urls.size, u)) if urls.size > 1
              files = downloader.download_mp3(u)
              next if files.nil?
              files.each do |f|
                break if canceled.call
                cleanup_dir = File.join(*f.split(File::SEPARATOR)[0...2])
                begin
                  prepared_files = FileWorker.new(f, bot, chat_id, worker_message).process
                  
                  prepared_files.each do |prepared_file|
                    break if canceled.call
                    unless File.exist?(prepared_file)
                      warn "Prepared file missing, skip send: #{prepared_file}"
                      next
                    end
                    messenger.send_audio(bot.api, chat_id, prepared_file, worker_message)
                  end
                ensure
                  # remove the directory.
                  begin
                    FileUtils.remove_entry(cleanup_dir)
                  rescue Errno::ENOENT
                    warn "Cleanup directory does not exist: #{cleanup_dir}"
                  rescue => e
                    warn "Failed to remove cleanup directory #{cleanup_dir}: #{e.class}: #{e.message}"
                  end
                end
              end
            end

            if canceled.call
              bot.api.send_message(chat_id:, text: t(locale_message, :stopped))
            else
              bot.api.send_message(chat_id:, text: t(locale_message, :done))
              kb = [[
                Telegram::Bot::Types::InlineKeyboardButton.new(text: "#{t(locale_message, :text_share_btn)}", switch_inline_query: t(locale_message, :shared_text))
              ]]
              markup = Telegram::Bot::Types::InlineKeyboardMarkup.new(inline_keyboard: kb)
              bot.api.send_message(chat_id:, text: t(locale_message, :share_action_text), reply_markup: markup)
            end
          rescue => e
            warn "Download processing failed for chat #{chat_id}: #{e.class}: #{e.message}"
            begin
              bot.api.send_message(chat_id:, text: t(locale_message, :download_failed))
            rescue => notify_error
              warn "Failed to notify user of download error for chat #{chat_id}: #{notify_error.class}: #{notify_error.message}"
            end
          ensure
            downloads_mutex.synchronize { downloads.delete(chat_id) }
          end
        end
      rescue => e
        downloads_mutex.synchronize { downloads.delete(chat_id) }
        warn "Download setup failed for chat #{chat_id}: #{e.class}: #{e.message}"
        begin
          bot.api.send_message(chat_id:, text: t(locale_message, :download_failed))
        rescue => notify_error
          warn "Failed to notify user of download error for chat #{chat_id}: #{notify_error.class}: #{notify_error.message}"
        end
      end
    else
      bot.api.send_message(chat_id: message.chat.id, text: t(message, :start))
    end
  end
end
