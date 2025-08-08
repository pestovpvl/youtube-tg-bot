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

TG_PROXY        = ENV['TG_PROXY']        # прокси для Telegram-клиента
YT_PROXY        = ENV['YT_PROXY']        # общий прокси для yt-dlp (страна, где видео доступно)
YT_COOKIES      = ENV['YT_COOKIES']      # путь к cookies.txt (если нужно)
YT_GEO          = ENV['YT_GEO']          # целевая страна для гео-байпаса, напр. "US"
YT_GEO_PROXY    = ENV['YT_GEO_PROXY']    # прокси для geo-verification (опционально)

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
  ] + geo_flags
end

def geo_flags
  flags = ["--geo-bypass"]
  flags += ["--geo-bypass-country", ENV['YT_GEO']] if ENV['YT_GEO'].to_s != ""
  flags
end

def add_network_flags(cmd)
  cmd += ["--proxy",   ENV['YT_PROXY']]             if ENV['YT_PROXY'].to_s != ""
  cmd += ["--cookies", ENV['YT_COOKIES']]           if ENV['YT_COOKIES'].to_s != ""
  cmd += ["--geo-verification-proxy", ENV['YT_GEO_PROXY']] if ENV['YT_GEO_PROXY'].to_s != ""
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
  stdout, stderr, _status = Open3.capture3(*cmd)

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

  out, _err, _ = Open3.capture3(*cmd) # stderr игнорируем
  out.split("\n").map(&:strip).reject(&:empty?) || []
end

# === Обработка видео или плейлиста ===
def download_entrypoint(url)
  if url.include?('list=')
    links = get_playlist_urls(url)
    return [], "❗ В плейлисте нет доступных видео" if links.empty?

    all = []
    links.each_with_index do |v, i|
      puts "▶️ [#{i+1}/#{links.size}] #{v}"
      files, _ = download_audio(v) # одиночные ошибки пропускаем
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
        files.map { |f| File.dirname(f) }.uniq.each { |dir| FileUtils.rm_rf(dir) }
        bot.api.send_message(chat_id: chat_id, text: "✅ Готово! Отправлено: #{sent}")
      end
    else
      bot.api.send_message(chat_id: chat_id, text: "❗ Пожалуйста, отправьте ссылку на YouTube видео или плейлист.")
    end
  end
end
