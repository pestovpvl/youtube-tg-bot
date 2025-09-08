require 'faraday'
require_relative 'locales'

class Messenger
  def send_audio(api, chat_id, path)
    title = File.basename(path, '.mp3')
    api.send_audio(chat_id:, audio: Faraday::UploadIO.new(path, 'audio/mpeg'), title:)
  rescue => e
    warn "#{t(message, :send_failed)} #{e}"
    send_as_document(api, chat_id, path, title)
  ensure
    File.delete(path) rescue nil
  end

  private

  def send_as_document(api, chat_id, path, title)
    api.send_document(chat_id:, document: Faraday::UploadIO.new(path, 'application/octet-stream'), caption: title)
  end
end
