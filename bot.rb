#!/usr/bin/env ruby
require 'dotenv/load'
require 'telegram/bot'
require 'fileutils'
require_relative 'youtube_downloader'
require_relative 'messenger'
require_relative 'locales'
require_relative 'file_worker'
require_relative 'download_manager'
require_relative 'telegram_utils'
require_relative 'downloads_repository'
require_relative 'source_url_sanitizer'

class NullDownloadsRepository
  def create(**)
    nil
  end

  def mark_processing(_job_id)
    nil
  end

  def mark_done(_job_id)
    nil
  end

  def mark_canceled(_job_id)
    nil
  end

  def mark_failed(_job_id, _error_message = nil)
    nil
  end
end

TOKEN = ENV['TELEGRAM_TOKEN'] or abort 'Set TELEGRAM_TOKEN in .env'
PROXY = ENV['TG_PROXY']

def env_integer_with_default(name, default, min: nil)
  raw = ENV[name]&.strip
  value =
    if raw.nil? || raw.empty? || !raw.match?(/\A[+-]?\d+\z/)
      default
    else
      raw.to_i
    end

  min ? [value, min].max : value
end

TELEGRAM_CONNECTION_TIMEOUT = env_integer_with_default('TELEGRAM_CONNECTION_TIMEOUT', 60, min: 1)
TELEGRAM_CONNECTION_OPEN_TIMEOUT = env_integer_with_default('TELEGRAM_CONNECTION_OPEN_TIMEOUT', 30, min: 1)

MAX_CONCURRENT_DOWNLOADS = (ENV['MAX_CONCURRENT_DOWNLOADS'] || 3).to_i
PROGRESS_EVERY = [(ENV['PROGRESS_EVERY'] || 5).to_i, 1].max
Thread.report_on_exception = true
downloads = DownloadManager.new(max_concurrent: MAX_CONCURRENT_DOWNLOADS)
downloads_repo =
  begin
    DownloadsRepository.new
  rescue StandardError => e
    warn "DownloadsRepository initialization failed: #{e.class}: #{e.message}"
    NullDownloadsRepository.new
  end

Telegram::Bot.configure do |config|
  config.connection_timeout = TELEGRAM_CONNECTION_TIMEOUT
  config.connection_open_timeout = TELEGRAM_CONNECTION_OPEN_TIMEOUT
end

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

        cancel_result = downloads.cancel(chat_id, job_id, message.from&.id)
        if cancel_result == :canceled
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

    source_url = SourceUrlSanitizer.sanitize(text[%r{https?://\S+}])

    if text =~ %r{https?://}
      chat_id = message.chat.id
      locale_message = message
      downloader = YouTubeDownloader.new(bot, chat_id)
      messenger  = Messenger.new

      active = false
      reserved = false
      has_stop_button = false
      user_id = message.from&.id
      reserve_status, state = downloads.reserve(chat_id, user_id)
      active = reserve_status == :active
      reserved = reserve_status == :reserved
      has_stop_button = state && state[:has_stop_button] || false

      if active
        if has_stop_button
          TelegramUtils.send_message_with_retry(bot.api, chat_id, t(message, :already_downloading), sleep_on_retry: false)
        else
          TelegramUtils.send_message_with_retry(bot.api, chat_id, t(message, :download_in_progress), sleep_on_retry: false)
        end
        next
      end

      unless reserved
        TelegramUtils.send_message_with_retry(
          bot.api,
          chat_id,
          t(message, :server_busy, MAX_CONCURRENT_DOWNLOADS),
          sleep_on_retry: false
        )
        next
      end

      job_id = state[:job_id]
      downloads_repo.create(
        job_id: job_id,
        chat_id: chat_id,
        user_id: user_id,
        source_url: source_url,
        status: 'received'
      )

      begin
        urls = downloader.urls_from(text)
        if urls.empty?
          downloads.finish(chat_id)
          downloads_repo.mark_failed(job_id, 'No downloadable URLs were extracted from the request')
          TelegramUtils.send_message_with_retry(bot.api, chat_id, t(locale_message, :failed), sleep_on_retry: false)
          next
        end

        downloads.set_has_stop_button(chat_id, urls.size > 1)

        if downloader.playlist_truncated?
          TelegramUtils.send_message_with_retry(
            bot.api,
            chat_id,
            t(locale_message, :playlist_limited, YouTubeDownloader::MAX_PLAYLIST_ITEMS, downloader.playlist_raw_total),
            sleep_on_retry: false
          )
        end

        TelegramUtils.send_message_with_retry(bot.api, chat_id, t(locale_message, :received), sleep_on_retry: false)

        if urls.size > 1
          kb = [[
            Telegram::Bot::Types::InlineKeyboardButton.new(
              text: t(locale_message, :stop_button),
              callback_data: "stop:#{job_id}"
            )
          ]]
          markup = Telegram::Bot::Types::InlineKeyboardMarkup.new(inline_keyboard: kb)
          TelegramUtils.send_message_with_retry(
            bot.api,
            chat_id,
            t(locale_message, :stop_ready),
            reply_markup: markup,
            sleep_on_retry: false
          )
        end

        worker_message = locale_message
        Thread.new do
          downloads_repo.mark_processing(job_id)
          canceled = lambda do
            downloads.canceled?(chat_id, job_id)
          end
          sent_any_audio = false
          had_download_failure = false

          begin
            urls.each_with_index do |u, idx|
              break if canceled.call
              if urls.size > 1 && (idx.zero? || (idx + 1) % PROGRESS_EVERY == 0 || (idx + 1) == urls.size)
                TelegramUtils.send_message_with_retry(
                  bot.api,
                  chat_id,
                  t(locale_message, :processing, idx + 1, urls.size, u),
                  sleep_on_retry: false
                )
              end
              files = downloader.download_mp3(u)
              if files.nil?
                had_download_failure = true
                next
              end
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
                    sent_ok = messenger.send_audio(bot.api, chat_id, prepared_file, worker_message)
                    sent_any_audio ||= !!sent_ok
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
              downloads_repo.mark_canceled(job_id)
              TelegramUtils.send_message_with_retry(bot.api, chat_id, t(locale_message, :stopped), sleep_on_retry: false)
            elsif sent_any_audio
              downloads_repo.mark_done(job_id)
              TelegramUtils.send_message_with_retry(bot.api, chat_id, t(locale_message, :done), sleep_on_retry: false)
              kb = [[
                Telegram::Bot::Types::InlineKeyboardButton.new(text: "#{t(locale_message, :text_share_btn)}", switch_inline_query: t(locale_message, :shared_text))
              ]]
              markup = Telegram::Bot::Types::InlineKeyboardMarkup.new(inline_keyboard: kb)
              TelegramUtils.send_message_with_retry(
                bot.api,
                chat_id,
                t(locale_message, :share_action_text),
                reply_markup: markup,
                sleep_on_retry: false
              )
            elsif !had_download_failure
              downloads_repo.mark_failed(job_id, 'Download completed without any deliverable audio files')
              TelegramUtils.send_message_with_retry(bot.api, chat_id, t(locale_message, :download_failed), sleep_on_retry: false)
            else
              downloads_repo.mark_failed(job_id, 'One or more items failed during download or delivery')
            end
          rescue => e
            downloads_repo.mark_failed(job_id, "#{e.class}: #{e.message}")
            warn "Download processing failed for chat #{chat_id}: #{e.class}: #{e.message}"
            begin
              TelegramUtils.send_message_with_retry(bot.api, chat_id, t(locale_message, :download_failed), sleep_on_retry: false)
            rescue => notify_error
              warn "Failed to notify user of download error for chat #{chat_id}: #{notify_error.class}: #{notify_error.message}"
            end
          ensure
            downloads.finish(chat_id)
          end
        end
      rescue => e
        downloads.finish(chat_id)
        downloads_repo.mark_failed(job_id, "#{e.class}: #{e.message}")
        warn "Download setup failed for chat #{chat_id}: #{e.class}: #{e.message}"
        begin
          TelegramUtils.send_message_with_retry(bot.api, chat_id, t(locale_message, :download_failed), sleep_on_retry: false)
        rescue => notify_error
          warn "Failed to notify user of download error for chat #{chat_id}: #{notify_error.class}: #{notify_error.message}"
        end
      end
    else
      TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t(message, :start), sleep_on_retry: false)
    end
  end
end
