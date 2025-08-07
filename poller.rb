#!/usr/bin/env ruby
require 'telegram/bot'
require 'json'
require 'faraday'
require 'securerandom'
require 'fileutils'
require 'open3'
require 'pry'
require 'dotenv'
Dotenv.load

token = ENV['TELEGRAM_TOKEN']
abort 'TELEGRAM_TOKEN is not set' unless token

proxy_url = ENV['TG_PROXY'] || 'http://proxyuser:proxypassword@155.94.173.10:3128'
faraday_proxy = { proxy: proxy_url }

def download_audio(url)
  output_dir = "downloads/#{SecureRandom.hex(4)}"
  FileUtils.mkdir_p(output_dir)
  output_template = "#{output_dir}/%(title)s.%(ext)s"

  cmd = [
    "yt-dlp",
    "--extract-audio",
    "--audio-format", "mp3",
    "--audio-quality", "0",
    "--user-agent", "Mozilla/5.0",
    "--no-check-certificate",
    "-o", output_template,
    url
  ]

  # Добавить proxy (если нужен напрямую для yt-dlp)
  proxy_url = ENV['YT_PROXY']
  cmd += ["--proxy", proxy_url] if proxy_url

  puts "Running: #{cmd.join(' ')}"
  system(*cmd)

  files = Dir.glob("#{output_dir}/*.mp3")
  return files, "❗ Видео не найдено" if files.empty?

  [files, nil]
end

if ENV['DEBUG'] == 'true'
  puts "🔗 Введите ссылку на видео или плейлист:"
  input = gets.chomp
  files, error = download_audio(input)

  if error
    puts error
  else
    puts "✅ Загружено файлов: #{files.size}"
    files.each { |f| puts "- #{f}" }
  end

  exit
end

Telegram::Bot::Client.run(token, http_client: Faraday.new(faraday_proxy)) do |bot|
  puts 'Poller started'
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)
    chat_id = message.chat.id
    text = message.text&.strip

    if text&.match?(%r{^(https?://)?(www\.)?(youtube\.com/watch\?v=|youtu\.be/)[\w-]+}) || text&.include?('playlist?list=')
      bot.api.send_message(chat_id: chat_id, text: "🔄 Загружаю аудио...")

      files, error = download_audio(text)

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
