require 'faraday'
require_relative 'locales'
require_relative 'file_worker'
require_relative 'telegram_utils'

class Messenger
  def send_audio(api, chat_id, path, message, title: nil)
    title = title.to_s.strip
    title = File.basename(path, File.extname(path)) if title.empty?
    size = nil
    size = File.size(path)
    if size > FileWorker::MAX_UPLOAD_BYTES
      # Defensive: splitting can fail or still leave an oversized part, so fall back to document upload.
      warn "File too large for audio send (#{size} bytes), sending as document: #{path}"
      return send_as_document(api, chat_id, path, title, message)
    end

    api.send_audio(chat_id:, audio: Faraday::UploadIO.new(path, 'audio/mpeg'), title:)
  rescue Telegram::Bot::Exceptions::ResponseError => e
    warn "#{t(message, :send_failed)} #{e} (size=#{size || 'unknown'})"
    send_audio_fallback(api, chat_id, path, title, message, e)
  rescue => e
    warn "#{t(message, :send_failed)} #{e} (size=#{size || 'unknown'})"
    send_as_document(api, chat_id, path, title, message)
  ensure
    File.delete(path) rescue nil
  end

  private

  def send_audio_fallback(api, chat_id, path, title, message, error)
    oversized = error&.error_code == 413 || error.to_s.include?('Request Entity Too Large')
    TelegramUtils.send_message_with_retry(api, chat_id, t(message, :files_uploads_issue), sleep_on_retry: false) if oversized
    send_as_document(api, chat_id, path, title, message)
  end

  def send_as_document(api, chat_id, path, title, message)
    api.send_document(chat_id:, document: Faraday::UploadIO.new(path, 'application/octet-stream'), caption: title)
  rescue => e
    warn "#{t(message, :send_failed)} #{e}"
  end
end
