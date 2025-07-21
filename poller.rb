#!/usr/bin/env ruby
require 'telegram/bot'
require 'json'
require 'faraday'
require 'securerandom'
require 'fileutils'
require 'open3'

token = ENV['TELEGRAM_TOKEN']
abort 'TELEGRAM_TOKEN is not set' unless token

def download_audio(url, chat_id)
  if url.include?("playlist?list=")
    ids = `yt-dlp --ignore-errors --flat-playlist --get-id --extractor-args "youtube:skip=dash" "#{url}"`.split("\n")
    return [nil, "Не удалось получить видео из плейлиста."] if ids.empty?

    downloaded_files = []

    ids.each do |vid|
      video_url = "https://www.youtube.com/watch?v=#{vid}"
      filename = "audio_#{SecureRandom.hex(4)}.mp3"
      cmd = ["yt-dlp", "--ignore-errors", "--extract-audio", "--audio-format", "mp3", "-o", filename, video_url]

      puts "Running: #{cmd.join(' ')}"
      stdout_str, stderr_str, status = Open3.capture3(*cmd)

      if status.success? && File.exist?(filename)
        downloaded_files << filename
      else
        puts "Ошибка загрузки #{video_url}: #{stderr_str}"
      end
    end

    return [downloaded_files, nil] if downloaded_files.any?
    return [nil, "Не удалось скачать ни одно аудио из плейлиста."]
  else
    filename = "audio_#{SecureRandom.hex(4)}.mp3"
    cmd = ["yt-dlp", "--ignore-errors", "--extract-audio", "--audio-format", "mp3", "-o", filename, url]

    puts "Running: #{cmd.join(' ')}"
    stdout_str, stderr_str, status = Open3.capture3(*cmd)

    unless status.success?
      puts "Download failed: #{stderr_str}"
      return [nil, "Ошибка загрузки: #{stderr_str}"]
    end

    if File.exist?(filename)
      [[filename], nil]
    else
      [nil, "Файл не найден после загрузки"]
    end
  end
end

Telegram::Bot::Client.run(token) do |bot|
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
      end
    else
      bot.api.send_message(chat_id: chat_id, text: "❗ Пожалуйста, отправьте ссылку на YouTube видео или плейлист.")
    end
  end
end