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

def download_audio_or_playlist(url)
  is_playlist = url.include?('playlist?list=')
  all_files = []

  if is_playlist
    puts "📋 Получаю ссылки из плейлиста..."
    list_cmd = ["yt-dlp", "--flat-playlist", "--print", "%(url)s", url]
    video_urls = `#{list_cmd.join(' ')}`.split("\n")

    puts "🎞 Найдено #{video_urls.size} видео"

    video_urls.each_with_index do |video_url, i|
      puts "▶️ [#{i + 1}/#{video_urls.size}] Скачиваю #{video_url}"
      files, error = download_audio("https://www.youtube.com/watch?v=#{video_url}")
      if error
        puts "❌ Ошибка: #{error}"
        next
      end
      all_files.concat(files)
    end
  else
    files, error = download_audio(url)
    return files, error
  end

  return all_files, all_files.empty? ? "❗ Не удалось скачать ни одно видео" : nil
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
