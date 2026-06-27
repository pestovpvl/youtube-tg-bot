#!/usr/bin/env ruby
require 'dotenv/load'
require 'telegram/bot'
require 'fileutils'
require 'tempfile'
require_relative 'youtube_downloader'
require_relative 'messenger'
require_relative 'locales'
require_relative 'file_worker'
require_relative 'download_manager'
require_relative 'telegram_utils'
require_relative 'downloads_repository'
require_relative 'source_url_sanitizer'
require_relative 'content_repository'
require_relative 'ai_thinking_service'
require_relative 'youtube_transcript_extractor'
require_relative 'audio_transcription_service'
require_relative 'youtube_content_service'
require_relative 'telegram_file_downloader'
require_relative 'message_content_helper'
require_relative 'safe_text_helper'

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
MAX_CONCURRENT_AI_JOBS = [(ENV['MAX_CONCURRENT_AI_JOBS'] || 2).to_i, 1].max
PROGRESS_EVERY = [(ENV['PROGRESS_EVERY'] || 5).to_i, 1].max
Thread.report_on_exception = true
downloads = DownloadManager.new(max_concurrent: MAX_CONCURRENT_DOWNLOADS)
ai_jobs = DownloadManager.new(max_concurrent: MAX_CONCURRENT_AI_JOBS)
downloads_repo =
  begin
    DownloadsRepository.new
  rescue StandardError => e
    warn "DownloadsRepository initialization failed: #{e.class}: #{e.message}"
    NullDownloadsRepository.new
  end
content_repo =
  begin
    ContentRepository.new
  rescue StandardError => e
    warn "ContentRepository initialization failed: #{e.class}: #{e.message}"
    nil
  end
ai_service = AIThinkingService.new
transcript_extractor = YouTubeTranscriptExtractor.new
audio_transcription_service = AudioTranscriptionService.new
youtube_content_service =
  if content_repo
    YouTubeContentService.new(
      content_repo: content_repo,
      transcript_extractor: transcript_extractor,
      audio_transcription_service: audio_transcription_service,
      downloader_factory: -> { YouTubeDownloader.new(nil, nil) }
    )
  end

def allowed_ai_user?(user_id)
  allowed_ids = ENV.fetch('ALLOWED_AI_USER_IDS', '')
                   .split(',')
                   .map { |id| id.strip.to_i }
                   .reject(&:zero?)
  allowed_ids.include?(user_id.to_i)
end

def message_lang(message, content_repo)
  stored = content_repo&.language_for(message.from&.id)
  return stored if stored

  message.from&.language_code.to_s.downcase.start_with?('ru') ? 'ru' : 'en'
end

def material_text(material)
  [
    material && material['cleaned_text'],
    material && material['transcript'],
    material && material['original_text']
  ].map { |value| SafeTextHelper.safe_text(value) }
   .find { |value| !value.strip.empty? }
   .to_s
end

def material_transcript(material)
  SafeTextHelper.safe_text(material && material['transcript']).strip
end

def material_title(material)
  title = SafeTextHelper.safe_text(material && material['title']).strip
  title.empty? ? "material-#{material && material['id']}" : title
end

def estimate_minutes(text)
  words = text.to_s.split(/\s+/).reject(&:empty?).size
  [[(words / 150.0).ceil, 1].max, 999].min
end

def transcription_progress(bot, chat_id, lang)
  progress_notifier = TelegramUtils::ProgressNotifier.new(bot.api, chat_id)
  lambda do |stage, details|
    key =
      case stage
      when :checking_subtitles then :checking_subtitles
      when :preparing_audio then :preparing_transcription_audio
      when :transcribing_part then :transcribing_part
      end
    next unless key

    args = stage == :transcribing_part ? [details[:index], details[:total]] : []
    progress_notifier.notify(t_lang(lang, key, *args))
  end
end

def transcript_message(lang, transcript)
  "#{t_lang(lang, :transcript_ready)}\n\n#{transcript}"
end

def send_transcript(bot, chat_id, lang, transcript)
  TelegramUtils.send_long_text(bot.api, chat_id, transcript_message(lang, transcript))
end

def send_transcript_async(bot, chat_id, lang, transcript)
  Thread.new do
    send_transcript(bot, chat_id, lang, transcript)
  rescue => e
    error_message = SafeTextHelper.safe_text(e.message)
    error_location = SafeTextHelper.safe_text(e.backtrace&.first)
    warn "Transcript send failed: #{e.class}: #{error_message} at #{error_location}"
  end
end

def transcript_file_name(material)
  base = material_title(material)
         .gsub(/[^\p{Alnum}\-_. ]/u, ' ')
         .gsub(/\s+/, ' ')
         .strip
  base = 'transcript' if base.empty?
  "#{base[0, 80]}-transcript.txt"
end

def send_transcript_file(bot, chat_id, material, lang, transcript)
  Tempfile.create(['transcript-', '.txt']) do |file|
    file.binmode
    file.write(transcript_message(lang, transcript))
    file.flush

    bot.api.send_document(
      chat_id:,
      document: Faraday::UploadIO.new(file.path, 'text/plain', transcript_file_name(material)),
      caption: t_lang(lang, :transcript_file_ready)
    )
  end
  true
rescue => e
  error_message = SafeTextHelper.safe_text(e.message)
  error_location = SafeTextHelper.safe_text(e.backtrace&.first)
  warn "Transcript file send failed: #{e.class}: #{error_message} at #{error_location}"
  false
end

def send_transcript_file_async(bot, chat_id, material, lang, transcript)
  Thread.new do
    send_transcript_file(bot, chat_id, material, lang, transcript)
  end
end

def material_markup(material_id, lang)
  kb = [
    [
      Telegram::Bot::Types::InlineKeyboardButton.new(
        text: t_lang(lang, :make_audio_button),
        callback_data: "content:audio:#{material_id}"
      ),
      Telegram::Bot::Types::InlineKeyboardButton.new(
        text: t_lang(lang, :transcript_button),
        callback_data: "content:transcript:#{material_id}"
      ),
      Telegram::Bot::Types::InlineKeyboardButton.new(
        text: t_lang(lang, :transcript_file_button),
        callback_data: "content:transcript_file:#{material_id}"
      )
    ],
    [
      Telegram::Bot::Types::InlineKeyboardButton.new(
        text: t_lang(lang, :summary_button),
        callback_data: "content:summary:#{material_id}"
      ),
      Telegram::Bot::Types::InlineKeyboardButton.new(
        text: t_lang(lang, :thinking_card_button),
        callback_data: "content:thinking:#{material_id}"
      )
    ],
    [
      Telegram::Bot::Types::InlineKeyboardButton.new(
        text: t_lang(lang, :ask_button),
        callback_data: "content:ask:#{material_id}"
      )
    ],
    [
      Telegram::Bot::Types::InlineKeyboardButton.new(
        text: t_lang(lang, :save_button),
        callback_data: "content:save:#{material_id}"
      )
    ]
  ]
  Telegram::Bot::Types::InlineKeyboardMarkup.new(inline_keyboard: kb)
end

def recent_outputs(content_repo, material_id)
  %w[summary thinking_card].map do |type|
    content_repo&.latest_output(material_id: material_id, output_type: type)
  end.compact
end

def reserve_ai_job(ai_jobs, chat_id, user_id)
  reserve_status, = ai_jobs.reserve(chat_id, user_id)
  reserve_status == :reserved
end

def telegram_media(message)
  [
    ['voice', 'voice'],
    ['audio', 'audio'],
    ['video', 'video'],
    ['document', 'document']
  ].each do |method_name, source_type|
    next unless message.respond_to?(method_name)

    file = message.public_send(method_name)
    next unless file && file.respond_to?(:file_id) && file.file_id

    return {
      file_id: file.file_id,
      source_type: source_type,
      title: telegram_media_title(file, source_type),
      mime_type: telegram_media_field(file, :mime_type),
      file_name: telegram_media_field(file, :file_name)
    }
  end

  nil
end

def supported_telegram_media?(media)
  return false unless media
  return true unless media[:source_type] == 'document'

  mime_type = media[:mime_type].to_s.downcase
  return true if mime_type.start_with?('audio/', 'video/')

  ext = File.extname(media[:file_name].to_s).downcase
  %w[.aac .aiff .flac .m4a .m4v .mkv .mov .mp3 .mp4 .mpeg .mpga .ogg .opus .wav .webm].include?(ext)
end

def telegram_media_title(file, source_type)
  [
    telegram_media_field(file, :file_name),
    telegram_media_field(file, :title),
    telegram_media_field(file, :mime_type),
    source_type
  ].find { |value| value && !value.to_s.strip.empty? }.to_s
end

def telegram_media_field(file, field)
  return file.public_send(field) if file.respond_to?(field)
  return nil unless file.respond_to?(:[])

  value = file[field.to_s]
  value || file[field]
rescue
  nil
end

def cleanup_downloaded_media(path)
  return unless path

  dir = File.expand_path(File.dirname(path))
  base_dir = File.expand_path(File.join('downloads', 'telegram_media'))
  if dir.start_with?("#{base_dir}#{File::SEPARATOR}")
    FileUtils.remove_entry(dir) if File.exist?(dir)
  else
    FileUtils.rm_f(path)
  end
rescue => e
  warn "Failed to cleanup Telegram media #{path}: #{e.class}: #{e.message}"
end

def delete_webhook_for_polling(bot)
  bot.api.delete_webhook(drop_pending_updates: false)
rescue => e
  warn "Failed to delete Telegram webhook before polling: #{e.class}: #{e.message}"
end

def log_incoming_message(message)
  return unless ENV['LOG_INCOMING_MESSAGES'].to_s == '1'

  text = MessageContentHelper.text_preview(message)
  media_type = telegram_media(message)&.fetch(:source_type, nil)
  warn "Incoming message chat=#{message.chat&.id} from=#{message.from&.id} media=#{media_type || 'none'} text=#{text.inspect}"
end

Telegram::Bot.configure do |config|
  config.connection_timeout = TELEGRAM_CONNECTION_TIMEOUT
  config.connection_open_timeout = TELEGRAM_CONNECTION_OPEN_TIMEOUT
end

Telegram::Bot::Client.run(TOKEN, proxy: PROXY) do |bot|
  # determine bot username for sharing link
  me = bot.api.get_me
  bot_username = me.username
  delete_webhook_for_polling(bot)
  warn "Bot poller started as @#{bot_username}"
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
      elsif data.start_with?('content:')
        _prefix, action, raw_material_id = data.split(':', 3)
        material_id = raw_material_id.to_i
        chat_id = message.message&.chat&.id
        lang = message.from&.language_code.to_s.downcase.start_with?('ru') ? 'ru' : 'en'

        unless chat_id && content_repo
          bot.api.answer_callback_query(callback_query_id: message.id)
          next
        end

        unless allowed_ai_user?(message.from&.id)
          bot.api.answer_callback_query(callback_query_id: message.id, text: t_lang(lang, :ask_not_allowed), show_alert: false)
          next
        end

        material = content_repo.find_material_for_user(
          material_id: material_id,
          telegram_user_id: message.from&.id,
          chat_id: chat_id
        )
        unless material
          bot.api.answer_callback_query(callback_query_id: message.id, text: t_lang(lang, :no_material), show_alert: false)
          next
        end

        lang = material['language'] || lang

        if action == 'ask'
          bot.api.answer_callback_query(callback_query_id: message.id, text: t_lang(lang, :ask_prompt), show_alert: false)
          TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :ask_prompt), sleep_on_retry: false)
          next
        elsif action == 'save'
          bot.api.answer_callback_query(callback_query_id: message.id, text: t_lang(lang, :material_saved), show_alert: false)
          TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :material_saved), sleep_on_retry: false)
          next
        end

        unless %w[summary thinking audio transcript transcript_file].include?(action)
          bot.api.answer_callback_query(callback_query_id: message.id)
          next
        end

        output_type =
          case action
          when 'summary' then 'summary'
          when 'thinking' then 'thinking_card'
          when 'transcript', 'transcript_file' then 'transcript'
          else 'audio'
          end
        cached_output = %w[audio transcript transcript_file].include?(action) ? nil : content_repo.latest_output(material_id: material_id, output_type: output_type)
        if cached_output && !cached_output['content_text'].to_s.strip.empty?
          bot.api.answer_callback_query(callback_query_id: message.id)
          TelegramUtils.send_message_with_retry(bot.api, chat_id, cached_output['content_text'], sleep_on_retry: false)
          next
        end

        if %w[transcript transcript_file].include?(action)
          existing_transcript = material_transcript(material)
          unless existing_transcript.empty?
            bot.api.answer_callback_query(callback_query_id: message.id)
            if action == 'transcript_file'
              send_transcript_file_async(bot, chat_id, material, lang, existing_transcript)
            else
              send_transcript_async(bot, chat_id, lang, existing_transcript)
            end
            next
          end

          unless material['source_type'] == 'link'
            bot.api.answer_callback_query(callback_query_id: message.id, text: t_lang(lang, :no_transcript), show_alert: false)
            next
          end
        end

        bot.api.answer_callback_query(
          callback_query_id: message.id,
          text: t_lang(lang, %w[transcript transcript_file].include?(action) ? :transcript_processing : :ai_processing),
          show_alert: false
        )

        unless %w[transcript transcript_file].include?(action) || ai_service.configured?
          TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :ai_not_configured), sleep_on_retry: false)
          next
        end

        unless reserve_ai_job(ai_jobs, chat_id, message.from&.id)
          TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :ai_busy, MAX_CONCURRENT_AI_JOBS), sleep_on_retry: false)
          next
        end

        Thread.new do
          begin
            if material_text(material).empty? && material['source_type'] == 'link'
              transcript = youtube_content_service.prepare_transcript(
                material,
                progress: transcription_progress(bot, chat_id, lang)
              )
              material = material.merge('transcript' => transcript)
              TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :analyzing_transcript)) unless %w[transcript transcript_file].include?(action)
            end

            case action
            when 'transcript', 'transcript_file'
              transcript = material_transcript(material)
              if transcript.empty?
                TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :no_transcript), sleep_on_retry: false)
                next
              end

              if action == 'transcript_file'
                send_transcript_file(bot, chat_id, material, lang, transcript)
              else
                send_transcript(bot, chat_id, lang, transcript)
              end
            when 'summary'
              text = ai_service.summarize(material, lang: lang, outputs: recent_outputs(content_repo, material_id))
              content_repo.create_output(material_id: material_id, output_type: 'summary', content_text: text)
              TelegramUtils.send_message_with_retry(bot.api, chat_id, text, sleep_on_retry: false)
            when 'thinking'
              text = ai_service.thinking_card(material, lang: lang, outputs: recent_outputs(content_repo, material_id))
              content_repo.create_output(material_id: material_id, output_type: 'thinking_card', content_text: text)
              TelegramUtils.send_message_with_retry(bot.api, chat_id, text, sleep_on_retry: false)
            when 'audio'
              source_text = material_text(material)
              if source_text.empty?
                TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :no_material), sleep_on_retry: false)
                next
              end

              title = material_title(material)
              tts_text = ai_service.tts_input(source_text)
              audio_path = ai_service.speech_to_file(tts_text, title: title)
              prepared_files = []
              begin
                prepared_files = FileWorker.new(audio_path, bot, chat_id, message.message).process
                messenger = Messenger.new
                sent_audio = false
                prepared_files.each do |prepared_file|
                  sent_audio ||= !!messenger.send_audio(bot.api, chat_id, prepared_file, message.message, title: title)
                end
                raise 'Generated audio could not be delivered' unless sent_audio
              ensure
                FileUtils.rm_f(([audio_path] + prepared_files).compact)
              end
              TelegramUtils.send_message_with_retry(
                bot.api,
                chat_id,
                t_lang(
                  lang,
                  tts_text.length < SafeTextHelper.safe_text(source_text).strip.length ? :audio_done_truncated : :audio_done,
                  title,
                  estimate_minutes(tts_text)
                ),
                sleep_on_retry: false
              )
            end
          rescue YouTubeContentService::AlreadyProcessing
            TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :transcription_in_progress), sleep_on_retry: false)
          rescue YouTubeContentService::StorageUnavailable
            TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :content_storage_unavailable), sleep_on_retry: false)
          rescue YouTubeContentService::UnsupportedSource
            TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :unsupported_youtube_source), sleep_on_retry: false)
          rescue => e
            error_message = SafeTextHelper.safe_text(e.message)
            error_location = SafeTextHelper.safe_text(e.backtrace&.first)
            warn "Content action failed: #{e.class}: #{error_message} at #{error_location}"
            TelegramUtils.send_message_with_retry(bot.api, chat_id, t_lang(lang, :ai_failed), sleep_on_retry: false)
          ensure
            ai_jobs.finish(chat_id)
          end
        end
      else
        bot.api.answer_callback_query(callback_query_id: message.id)
      end
      next
    end

    next unless message.is_a?(Telegram::Bot::Types::Message)
    log_incoming_message(message)
    lang = message_lang(message, content_repo)
    media = telegram_media(message)

    if media
      unless allowed_ai_user?(message.from&.id)
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ask_not_allowed), sleep_on_retry: false)
        next
      end

      unless content_repo
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :content_storage_unavailable), sleep_on_retry: false)
        next
      end

      unless audio_transcription_service.configured?
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ai_not_configured), sleep_on_retry: false)
        next
      end

      unless supported_telegram_media?(media)
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :unsupported_media), sleep_on_retry: false)
        next
      end

      unless reserve_ai_job(ai_jobs, message.chat.id, message.from&.id)
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ai_busy, MAX_CONCURRENT_AI_JOBS), sleep_on_retry: false)
        next
      end

      TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ai_processing), sleep_on_retry: false)
      Thread.new do
        downloaded_path = nil
        begin
          downloaded_path = TelegramFileDownloader.new(bot, TOKEN).download(file_id: media[:file_id], title: media[:title])
          transcript = audio_transcription_service.transcribe_file(downloaded_path, prompt: media[:title])
          material_id = content_repo.create_material(
            telegram_user_id: message.from&.id,
            chat_id: message.chat.id,
            message_id: message.message_id,
            source_type: media[:source_type],
            title: media[:title],
            transcript: transcript,
            language: lang
          )

          if material_id
            TelegramUtils.send_message_with_retry(
              bot.api,
              message.chat.id,
              t_lang(lang, :material_saved),
              reply_markup: material_markup(material_id, lang),
              sleep_on_retry: false
            )
          else
            TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :content_storage_unavailable), sleep_on_retry: false)
          end
        rescue => e
          warn "Telegram media processing failed: #{e.class}: #{e.message}"
          TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ai_failed), sleep_on_retry: false)
        ensure
          cleanup_downloaded_media(downloaded_path)
          ai_jobs.finish(message.chat.id)
        end
      end
      next
    end

    text = MessageContentHelper.incoming_text(message)
    next if text.empty?

    if text.start_with?('/language')
      unless content_repo
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :content_storage_unavailable), sleep_on_retry: false)
        next
      end

      requested_lang = text.split(/\s+/, 2)[1].to_s.strip.downcase
      unless %w[ru en].include?(requested_lang)
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :language_usage), sleep_on_retry: false)
        next
      end

      saved_lang = content_repo.set_language(telegram_user_id: message.from&.id, language: requested_lang)
      unless saved_lang
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :content_storage_unavailable), sleep_on_retry: false)
        next
      end

      TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(requested_lang, :language_set), sleep_on_retry: false)
      next
    end

    if text.start_with?('/ask') || text.start_with?('/question')
      command, question = text.split(/\s+/, 2)
      question = question.to_s.strip

      unless allowed_ai_user?(message.from&.id)
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ask_not_allowed), sleep_on_retry: false)
        next
      end

      if question.empty?
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ask_usage), sleep_on_retry: false)
        next
      end

      unless content_repo
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :content_storage_unavailable), sleep_on_retry: false)
        next
      end

      material = content_repo.last_material(telegram_user_id: message.from&.id, chat_id: message.chat.id)
      unless material
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :no_material), sleep_on_retry: false)
        next
      end

      unless ai_service.configured?
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ai_not_configured), sleep_on_retry: false)
        next
      end

      unless reserve_ai_job(ai_jobs, message.chat.id, message.from&.id)
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ai_busy, MAX_CONCURRENT_AI_JOBS), sleep_on_retry: false)
        next
      end

      TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ai_processing), sleep_on_retry: false)
      Thread.new do
        begin
          answer = ai_service.answer_question(
            material,
            question,
            lang: material['language'] || lang,
            outputs: recent_outputs(content_repo, material['id'])
          )
          content_repo.create_output(material_id: material['id'], output_type: 'custom_question', content_text: answer, metadata: { question: question })
          TelegramUtils.send_message_with_retry(bot.api, message.chat.id, answer, sleep_on_retry: false)
        rescue => e
          warn "Ask failed: #{e.class}: #{e.message}"
          TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t_lang(lang, :ai_failed), sleep_on_retry: false)
        ensure
          ai_jobs.finish(message.chat.id)
        end
      end
      next
    end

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
      material_id =
        if allowed_ai_user?(user_id)
          content_repo&.create_material(
            telegram_user_id: user_id,
            chat_id: chat_id,
            message_id: message.message_id,
            source_type: 'link',
            source_url: source_url,
            title: source_url,
            language: lang
          )
        end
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
              if material_id
                TelegramUtils.send_message_with_retry(
                  bot.api,
                  chat_id,
                  t_lang(lang, :material_saved),
                  reply_markup: material_markup(material_id, lang),
                  sleep_on_retry: false
                )
              end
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
      unless allowed_ai_user?(message.from&.id)
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t(message, :start), sleep_on_retry: false)
        next
      end

      material_id = content_repo&.create_material(
        telegram_user_id: message.from&.id,
        chat_id: message.chat.id,
        message_id: message.message_id,
        source_type: MessageContentHelper.forwarded_text?(message) ? 'forwarded_text' : 'text',
        title: text.lines.first.to_s.strip[0, 80],
        original_text: text,
        cleaned_text: text,
        language: lang
      )

      if material_id
        TelegramUtils.send_message_with_retry(
          bot.api,
          message.chat.id,
          t_lang(lang, :material_saved),
          reply_markup: material_markup(material_id, lang),
          sleep_on_retry: false
        )
      else
        TelegramUtils.send_message_with_retry(bot.api, message.chat.id, t(message, :start), sleep_on_retry: false)
      end
    end
  end
end
