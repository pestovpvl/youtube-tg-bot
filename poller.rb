#!/usr/bin/env ruby
require 'telegram/bot'
require 'json'
require 'faraday'
require 'securerandom'
require 'fileutils'
require 'open3'

token = ENV['TELEGRAM_TOKEN']
abort 'TELEGRAM_TOKEN is not set' unless token

# --- Настройки прокси ---
proxy_url = ENV['TG_PROXY'] || 'http://proxyuser:proxypassword@155.94.173.10:3128'
conn = Faraday.new(proxy: proxy_url)

def download_audio(url, chat_id)
  output_dir = "downloads/#{SecureRandom.hex(4)}"
  FileUtils.mkdir_p(output_dir)
  output_template = "#{output_dir}/%(title)s.%(ext)s"

cmd = [
  "yt-dlp",
  "--ignore-errors",
  "--no-abort-on-error",
  "--force-overwrites",
  "--extract-audio",
  "--audio-format", "mp3",
  "--yes-playlist",
  "-o", output_template,
  url
]

  puts "Running: #{cmd.join(' ')}"
  stdout_str, stderr_str, status = Open3.capture3(*cmd)

  unless status.success?
    puts "Download failed: #{stderr_str}"
    return [nil, "Ошибка загрузки: #{stderr_str}"]
  end

  files = Dir.glob("#{output_dir}/*.mp3")
  if files.empty?
    [nil, "Не удалось найти загруженные аудио."]
  else
    [files, nil]
  end
end

Telegram::Bot::Client.run(token, http_client: conn) do |bot|
  puts 'Poller started'
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)
    chat_id = message.chat.id
    text = message.text&.strip

    if text&.match?(%r{^(https?://)?(www\.)?(youtube\.com/watch\?v=|youtu\.be/)[\w-]+}) || text&.include?('playlist?list=')
      bot.api.send_message(chat_id: chat_id, text: "🔄 Загружаю аудио...")

      files, error = download_audio(text, chat_id)

      if error
        bot.api.send_message(chat_id: chat_id, text: error)
      else
        files.each do |filename|
          bot.api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(filename, 'audio/mpeg'))
          FileUtils.rm_f(filename)
        end
        FileUtils.rm_rf(File.dirname(files.first)) if files.any?
      end
    else
      bot.api.send_message(chat_id: chat_id, text: "❗ Пожалуйста, отправьте ссылку на YouTube видео или плейлист.")
    end
  end
end
