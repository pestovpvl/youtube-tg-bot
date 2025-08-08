#!/usr/bin/env ruby
# bot.rb
require 'telegram/bot'
require 'json'
require 'open3'
require 'securerandom'
require 'fileutils'
require 'dotenv/load'

TOKEN = ENV['TELEGRAM_TOKEN'] or abort 'Set TELEGRAM_TOKEN in .env'
PROXY = ENV['TG_PROXY'] # опционально

# --- настройки ---
MAX_PLAYLIST_ITEMS = (ENV['MAX_PLAYLIST_ITEMS'] || 20).to_i # ограничим, чтобы не заспамить чат
YTDLP = 'yt-dlp' # путь к yt-dlp если нужен абсолютный
COMMON_FLAGS = [
  '--ignore-errors',
  '--no-progress',
  '--extract-audio',
  '--audio-format', 'mp3',
  '--audio-quality', '0',
  # хак против SABR у YouTube:
  '--extractor-args', 'youtube:player_client=android'
]

def run_cmd(*cmd)
  stdout, stderr, status = Open3.capture3(*cmd)
  [stdout, stderr, status.success?]
end

def tmp_dir
  dir = File.join('downloads', SecureRandom.hex(6))
  FileUtils.mkdir_p(dir)
  dir
end

def is_playlist?(url)
  # Быстрое предположение + проверка yt-dlp -J
  return true if url.include?('playlist?') || url.include?('&list=')
  json, _err, ok = run_cmd(YTDLP, '-J', '--flat-playlist', url)
  ok && json.include?('"entries":')
end

def fetch_playlist_video_urls(url)
  json, err, ok = run_cmd(YTDLP, '-J', '--flat-playlist', url)
  unless ok
    warn "Playlist probe failed: #{err}"
    return []
  end
  data = JSON.parse(json)
  entries = data['entries'] || []
  entries.first(MAX_PLAYLIST_ITEMS).map do |e|
    # Иногда есть 'url' (ид), иногда 'id'
    vid = e['url'] || e['id']
    if vid&.match?(/^https?:\/\//)
      vid
    else
      # youtube flat даёт id — соберём ссылку
      "https://www.youtube.com/watch?v=#{vid}"
    end
  end
rescue => e
  warn "Playlist parse error: #{e}"
  []
end

def download_mp3(url, out_dir)
  template = File.join(out_dir, '%(title)s.%(ext)s')
  args = COMMON_FLAGS + ['-o', template, '--no-playlist', url]
  _out, err, ok = run_cmd(YTDLP, *args)
  unless ok
    warn "yt-dlp failed: #{err}"
    return []
  end
  Dir.glob(File.join(out_dir, '*.mp3'))
end

def send_audio(api, chat_id, path)
  title = File.basename(path, '.mp3')
  begin
    api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(path, 'audio/mpeg'), title: title)
  rescue => e
    warn "Send failed: #{e}"
    # fallback как документ
    api.send_document(chat_id: chat_id, document: Faraday::UploadIO.new(path, 'application/octet-stream'), caption: title)
  end
end

Telegram::Bot::Client.run(TOKEN, proxy: PROXY) do |bot|
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)
    text = message.text.to_s.strip
    next if text.empty?

    # Принимаем любой URL
    if text =~ %r{https?://}
      chat_id = message.chat.id
      bot.api.send_message(chat_id: chat_id, text: "Принял ссылку. Готовлю MP3… Это может занять время.")

      out = tmp_dir

      urls =
        if is_playlist?(text)
          fetch_playlist_video_urls(text)
        else
          [text]
        end

      if urls.empty?
        bot.api.send_message(chat_id: chat_id, text: "Не удалось получить элементы. Проверь ссылку.")
        next
      end

      urls.each_with_index do |u, idx|
        bot.api.send_message(chat_id: chat_id, text: "Обработка #{idx + 1}/#{urls.size}: #{u}")
        files = download_mp3(u, out)
        if files.empty?
          bot.api.send_message(chat_id: chat_id, text: "Не смог скачать аудио для:\n#{u}")
          next
        end
        files.each { |f| send_audio(bot.api, chat_id, f) }
        # чистим чтобы не раздувать диск между треками
        (files rescue []).each { |f| File.delete(f) rescue nil }
      end

      FileUtils.rm_rf(out) rescue nil
      bot.api.send_message(chat_id: message.chat.id, text: "Готово ✅")
    else
      bot.api.send_message(chat_id: message.chat.id, text: "Пришли ссылку на видео/плейлист YouTube, я верну MP3.")
    end
  end
end
