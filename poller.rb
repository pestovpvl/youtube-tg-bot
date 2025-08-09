# bot.rb
require 'telegram/bot'
require 'dotenv/load'
require 'securerandom'
require 'fileutils'
require 'open3'

TOKEN = ENV.fetch('TELEGRAM_TOKEN')

def youtube_url(text)
  m = text&.match(%r{https?://(www\.)?(youtube\.com|youtu\.be)[^\s]+})
  m && m[0]
end

def download_mp3s(url)
  dir = "downloads/#{SecureRandom.hex(6)}"
  FileUtils.mkdir_p(dir)
  template = "#{dir}/%(playlist_title,artist,uploader|Unknown) - %(title)s.%(ext)s"

  proxy = "http://155.94.173.10:3128"
  env = { "HTTP_PROXY"=>proxy, "HTTPS_PROXY"=>proxy } # на всякий случай для всех подпроцессов

  cmd = [
    "yt-dlp",
    "-4",
    "--proxy", proxy,
    "--geo-verification-proxy", proxy,
    "--geo-bypass", "--geo-bypass-country", "US",
    "--extractor-args", "youtube:player_client=android", # уводит от SABR
    "--ignore-errors", "--no-overwrites", "--yes-playlist",
    "--extract-audio", "--audio-format", "mp3", "--audio-quality", "0",
    "-o", template, url
  ]

  stdout, stderr, status = Open3.capture3(env, *cmd)
  puts stdout, stderr
  raise "yt-dlp failed" unless status.success?
  Dir.glob("#{dir}/*.mp3")
end

Telegram::Bot::Client.run(TOKEN) do |bot|
  bot.listen do |msg|
    next unless msg.is_a?(Telegram::Bot::Types::Message)
    url = youtube_url(msg.text)
    next unless url

    bot.api.send_message(chat_id: msg.chat.id, text: "Принял ссылку, работаю…")

    begin
      files = download_mp3s(url)
      if files.empty?
        bot.api.send_message(chat_id: msg.chat.id, text: "Ничего не скачалось 😕 (возможно, ограничения по доступу).")
        next
      end

      files.each do |path|
        bot.api.send_audio(
          chat_id: msg.chat.id,
          audio: Faraday::UploadIO.new(path, "audio/mpeg"),
          caption: File.basename(path, ".mp3")[0, 90]
        )
      end
    rescue => e
      bot.api.send_message(chat_id: msg.chat.id, text: "Ошибка: #{e.message}")
    end
  end
end
