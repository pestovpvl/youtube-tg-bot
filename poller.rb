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

# Прокси для Telegram (HTTP-клиента бота)
proxy_url = ENV['TG_PROXY'] || 'http://proxyuser:proxypassword@155.94.173.10:3128'
faraday_proxy = { proxy: proxy_url }

# Доп. настройки для yt-dlp
YT_PROXY   = ENV['YT_PROXY']   # например: http://user:pass@host:port
YT_COOKIES = ENV['YT_COOKIES'] # путь к cookies.txt, если нужно

def base_yt_args(output_template:)
  args = [
    "yt-dlp",
    "--ignore-errors",            # пропускать недоступные
    "--no-check-certificate",
    "--user-agent", "Mozilla/5.0",
    "--trim-filenames",           # чуть компактнее имена файлов
    "-o", output_template
  ]
  args += ["--proxy", YT_PROXY] if YT_PROXY && !YT_PROXY.empty?
  args += ["--cookies", YT_COOKIES] if YT_COOKIES && !YT_COOKIES.empty?
  args
end

def download_audio(url)
  output_dir = "downloads/#{SecureRandom.hex(4)}"
  FileUtils.mkdir_p(output_dir)
  output_template = "#{output_dir}/%(title)s.%(ext)s"

  cmd = base_yt_args(output_template: output_template) + [
    "--extract-audio",
    "--audio-format", "mp3",
    "--audio-quality", "0",
    url
  ]

  puts "Running: #{cmd.join(' ')}"
  system(*cmd)

  files = Dir.glob("#{output_dir}/*.mp3")
  return files, "❗ Видео не скачалось (#{url})" if files.empty?

  [files, nil]
end

def playlist_video_urls(url)
  cmd = base_yt_args(output_template: "%(title)s") + [
    "--flat-playlist",
    "--print", "%(webpage_url)s",
    url
  ]
  # Выполняем и забираем stdout
  stdout, stderr, status = Open3.capture3(*cmd)
  unless status.success?
    warn "yt-dlp playlist error: #{stderr}"
  end
  stdout.split("\n").map(&:strip).reject(&:empty?)
end

def download_audio_or_playlist(url)
  # если есть параметр list= — считаем плейлистом
  is_playlist = url.include?('list=')

  return download_audio(url) unless is_playlist

  puts "📋 Получаю ссылки из плейлиста..."
  urls = playlist_video_urls(url)
  puts "🎞 Найдено #{urls.size} элементов"

  all_files = []
  urls.each_with_index do |video_url, i|
    puts "▶️ [#{i + 1}/#{urls.size}] Скачиваю #{video_url}"
    files, error = download_audio(video_url)
    if error
      puts "❌ Пропуск: #{error}"
      next
    end
    all_files.concat(files)
  end

  return all_files, (all_files.empty? ? "❗ Не удалось скачать ни одно видео" : nil)
end

# Режим одиночного запуска без Telegram (для теста)
if ENV['DEBUG'] == 'true'
  puts "🔗 Введите ссылку на видео или плейлист:"
  input = STDIN.gets&.chomp.to_s.strip
  files, error = download_audio_or_playlist(input)

  if error
    puts error
  else
    puts "✅ Загружено файлов: #{files.size}"
    files.each { |f| puts "- #{f}" }
  end

  exit
end

# Telegram-бот
Telegram::Bot::Client.run(token, http_client: Faraday.new(faraday_proxy)) do |bot|
  puts 'Poller started'
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)
    chat_id = message.chat.id
    text = message.text&.strip

    if text&.match?(%r{^(https?://)?(www\.)?(youtube\.com/|youtu\.be/).+})
      bot.api.send_message(chat_id: chat_id, text: "🔄 Загружаю аудио...")

      files, error = download_audio_or_playlist(text)

      if error
        bot.api.send_message(chat_id: chat_id, text: error)
      else
        files.each do |filename|
          begin
            bot.api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(filename, 'audio/mpeg'))
          rescue => e
            bot.api.send_message(chat_id: chat_id, text: "⚠️ Не удалось отправить файл #{File.basename(filename)}: #{e.message}")
          ensure
            FileUtils.rm_f(filename)
          end
        end
        # Удаляем директории, где лежали файлы
        files.map { |f| File.dirname(f) }.uniq.each { |dir| FileUtils.rm_rf(dir) }
        bot.api.send_message(chat_id: chat_id, text: "✅ Готово! Отправлено: #{files.size}")
      end
    else
      bot.api.send_message(chat_id: chat_id, text: "❗ Пожалуйста, отправьте ссылку на YouTube видео или плейлист.")
    end
  end
end
