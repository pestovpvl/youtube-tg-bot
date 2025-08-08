#!/usr/bin/env ruby
require 'telegram/bot'
require 'json'
require 'faraday'
require 'securerandom'
require 'fileutils'
require 'open3'
require 'dotenv'
Dotenv.load

# === ENV ===
token = ENV['TELEGRAM_TOKEN']
abort 'TELEGRAM_TOKEN is not set' unless token

TG_PROXY   = ENV['TG_PROXY']    # прокси для Telegram клиента
YT_PROXY   = ENV['YT_PROXY']    # прокси для yt-dlp
YT_COOKIES = ENV['YT_COOKIES']  # cookies.txt если нужно

# === Telegram Faraday client ===
faraday_proxy = {}
faraday_proxy[:proxy] = TG_PROXY if TG_PROXY && !TG_PROXY.empty?

# === Общие флаги для yt-dlp ===
def yt_dlp_common_flags
  [
    "--ignore-errors",
    "--quiet",
    "--no-warnings",
    "--no-call-home",
    "--retries", "20",
    "--fragment-retries", "20",
    "--user-agent", "Mozilla/5.0",
    "--no-check-certificate"
  ]
end

def add_network_flags(cmd)
  cmd += ["--proxy",   YT_PROXY]   if YT_PROXY && !YT_PROXY.empty?
  cmd += ["--cookies", YT_COOKIES] if YT_COOKIES && !YT_COOKIES.empty?
  cmd
end

# === Скачивание одного видео ===
def download_audio(url)
  output_dir = "downloads/#{SecureRandom.hex(4)}"
  FileUtils.mkdir_p(output_dir)
  output_template = "#{output_dir}/%(title)s.%(ext)s"

  cmd = [
    "yt-dlp",
    *yt_dlp_common_flags,
    "--extract-audio", "--audio-format", "mp3", "--audio-quality", "0",
    "-o", output_template,
    url
  ]
  add_network_flags(cmd)

  puts "Running: #{cmd.join(' ')}"
  stdout, stderr, status = Open3.capture3(*cmd)

  files = Dir.glob("#{output_dir}/*.mp3")
  return [files, nil] unless files.empty?

  short_err = ([stdout, stderr].join("\n")).split("\n").last(12).join("\n")
  [files, "❗ Не удалось скачать: #{url}\n#{short_err}"]
end

# === Получение ссылок из плейлиста (тихо) ===
def get_playlist_urls(playlist_url)
  cmd = [
    "yt-dlp",
    *yt_dlp_common_flags,
    "--flat-playlist",
    "--print", "%(webpage_url)s",
    playlist_url
  ]
  add_network_flags(cmd)

  out, _err, _ = Open3.capture3(*cmd) # stderr игнорим
  out.split("\n").map(&:strip).reject(&:empty?) || []
end

# === Обработка видео или плейлиста ===
def download_entrypoint(url, notify: nil)
  if url.include?('list=')
    links = get_playlist_urls(url)
    return [], "❗ В плейлисте нет доступных видео" if links.empty?

    all = []
    links.each_with_index do |v, i|
      notify&.call("▶️ [#{i+1}/#{links.size}]")
      files, _ = download_audio(v) # ошибки по одиночным игнорим
      all.concat(files)
    end
    return [all, all.empty? ? "❗ Не удалось скачать ни одно видео" : nil]
  else
    return download_audio(url)
  end
end

# === DEBUG запуск ===
if ENV['DEBUG'] == 'true'
  puts "🔗 Введите ссылку на видео или плейлист:"
  input = STDIN.gets&.chomp.to_s.strip
  files, error = download_entrypoint(input)
  if error
    puts error
  else
    puts "✅ Загружено файлов: #{files.size}"
    files.each { |f| puts "- #{f}" }
  end
  exit
end

# === Telegram bot ===
Telegram::Bot::Client.run(token, http_client: Faraday.new(faraday_proxy)) do |bot|
  puts 'Poller started'
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)
    chat_id = message.chat.id
    text = message.text&.strip

    if text&.match?(%r{^(https?://)?(www\.)?(youtube\.com/|youtu\.be/).+})
      bot.api.send_message(chat_id: chat_id, text: "🔄 Загружаю аудио...")

      files, error = download_entrypoint(text)

      if error
        bot.api.send_message(chat_id: chat_id, text: error)
      else
        sent = 0
        files.each do |filename|
          begin
            bot.api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(filename, 'audio/mpeg'))
            sent += 1
          rescue => e
            bot.api.send_message(chat_id: chat_id, text: "⚠️ Не удалось отправить #{File.basename(filename)}: #{e.message}")
          ensure
            FileUtils.rm_f(filename)
          end
        end
        # удаляем временные папки
        files.map { |f| File.dirname(f) }.uniq.each { |dir| FileUtils.rm_rf(dir) }
        bot.api.send_message(chat_id: chat_id, text: "✅ Готово! Отправлено: #{sent}")
      end
    else
      bot.api.send_message(chat_id: chat_id, text: "❗ Пожалуйста, отправьте ссылку на YouTube видео или плейлист.")
    end
  end
end
