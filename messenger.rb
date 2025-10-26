require 'faraday'
require_relative 'locales'

class Messenger
  def send_audio(api, chat_id, path, message)
    title = File.basename(path, '.mp3')
    api.send_audio(chat_id:, audio: Faraday::UploadIO.new(path, 'audio/mpeg'), title:)
  rescue Telegram::Bot::Exceptions::ResponseError => e
    warn "#{t(message, :send_failed)} #{e}"
    send_audio_fallback(api, chat_id, path, title, message, e)
  rescue => e
    warn "#{t(message, :send_failed)} #{e}"
    send_as_document(api, chat_id, path, title, message)
  ensure
    File.delete(path) rescue nil
  end

  private

  def send_audio_fallback(api, chat_id, path, title, message, error)
    if error&.error_code == 413 || error.to_s.include?('Request Entity Too Large')
      api.send_message(chat_id:, text: t(message, :files_uploads_issue))
    end
    send_as_document(api, chat_id, path, title, message)
  end

  def send_as_document(api, chat_id, path, title, message)
    api.send_document(chat_id:, document: Faraday::UploadIO.new(path, 'application/octet-stream'), caption: title)
  rescue => e
    warn "#{t(message, :send_failed)} #{e}"
  end
end
