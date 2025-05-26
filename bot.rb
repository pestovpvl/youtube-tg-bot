#!/usr/bin/env ruby
require 'sinatra'
# Disable HostAuthorization check from Rack::Protection (we rely on Apache proxy for security)
set :protection, except: :host_authorization
# Use Puma web server for Sinatra (Ruby >=3 removed default WEBrick)
require 'puma'
# Explicitly load the Puma Rack handler so Sinatra can find the :puma adapter
require 'rack/handler/puma'
set :server, :puma
require 'json'
require 'sidekiq'
require 'telegram/bot'
require 'faraday'
require 'securerandom'
require 'fileutils'

# Configure Sidekiq Redis connection
redis_url = ENV.fetch('REDIS_URL', 'redis://redis:6379/0')
Sidekiq.configure_server do |config|
  config.redis = { url: redis_url }
end
Sidekiq.configure_client do |config|
  config.redis = { url: redis_url }
end

# Worker to download audio from YouTube and send it
class DownloadWorker
  include Sidekiq::Worker

  # perform downloads a single video or initializes playlist download tasks
  # @param video_url [String] YouTube video URL or playlist URL
  # @param chat_id [Integer] Telegram chat ID
  # @param playlist_item [Boolean] internal flag: true if this job is a playlist child task
  def perform(video_url, chat_id, playlist_item = false)
    token = ENV['TELEGRAM_TOKEN']
    # Handle playlist initial request: enqueue individual video jobs
    if video_url.include?('playlist?list=') && !playlist_item
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.send_message(chat_id: chat_id, text: 'Обнаружен плейлист. Создаю задачи для каждого видео...')
      end
      # Get list of video IDs and enqueue jobs
      ids = `yt-dlp --flat-playlist --get-id "#{video_url}"`.split("\n")
      if ids.empty?
        Telegram::Bot::Client.run(token) do |bot|
          bot.api.send_message(chat_id: chat_id, text: 'Не удалось получить список видео из плейлиста.')
        end
      else
        ids.each do |vid|
          # enqueue each video as a playlist child task (skip per-video start message)
          DownloadWorker.perform_async("https://www.youtube.com/watch?v=#{vid}", chat_id, true)
        end
        # Notify when all tasks have been created
        Telegram::Bot::Client.run(token) do |bot|
          bot.api.send_message(chat_id: chat_id, text: "Задачи для #{ids.size} видео плейлиста созданы и запущены.")
        end
      end
      return
    end

    # Notify user for single video (skip for playlist child tasks)
    unless playlist_item
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.send_message(chat_id: chat_id, text: 'Начинаю загрузку аудио...')
      end
    end

    tmp_dir = '/tmp'
    FileUtils.mkdir_p(tmp_dir)
    id = SecureRandom.uuid
    # Embed YouTube title in filename (sanitized by yt-dlp) before unique ID
    output_template = File.join(tmp_dir, "%(title)s-#{id}.%(ext)s")

    # Download audio via yt-dlp
    system('yt-dlp', '-x', '--audio-format', 'mp3', '-o', output_template, video_url)

    # Locate downloaded file (matches any filename containing our unique ID)
    file = Dir.glob(File.join(tmp_dir, "*#{id}.*")).first
    unless file && File.exist?(file)
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.send_message(chat_id: chat_id, text: 'Не удалось скачать аудио.')
      end
      return
    end

    max_size = 50 * 1024 * 1024 # 50 MB
    size = File.size(file)
    if size > max_size
      mb = (size.to_f / (1024 * 1024)).round(1)
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.send_message(chat_id: chat_id, text: "Файл слишком большой (#{mb} MB). Пробую конвертировать в более низком качестве...")
      end
      bitrates = %w[64k 48k 32k 16k]
      sent = false
      last_size = nil
      bitrates.each do |br|
        # Create low-bitrate version based on original filename
        lower_file = file.sub(/\.mp3$/, "_#{br}.mp3")
        system('ffmpeg', '-i', file, '-b:a', br, '-y', lower_file)
        if File.exist?(lower_file)
          last_size = File.size(lower_file)
          if last_size <= max_size
            Telegram::Bot::Client.run(token) do |bot|
              bot.api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(lower_file, 'audio/mpeg'))
            end
            sent = true
            File.delete(lower_file)
            break
          end
        end
        File.delete(lower_file) if File.exist?(lower_file)
      end
      unless sent
        if last_size
          mb_low = (last_size.to_f / (1024 * 1024)).round(1)
          msg = "Даже после конвертации размер #{mb_low} MB превышает лимит 50 MB."
        else
          msg = 'Не удалось переконвертировать аудио.'
        end
        Telegram::Bot::Client.run(token) do |bot|
          bot.api.send_message(chat_id: chat_id, text: msg)
        end
      end
    else
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(file, 'audio/mpeg'))
      end
    end

    File.delete(file) if File.exist?(file)
  end
end

# Sinatra application for Telegram webhook
set :bind, '0.0.0.0'
set :port, ENV.fetch('PORT', 4567)

post '/webhook' do
  payload = request.body.read
  update = JSON.parse(payload) rescue {}
  msg = update['message'] || update['edited_message']
  if msg && msg['text']
    text = msg['text'].strip
    chat_id = msg['chat']['id']
    # Match YouTube link
    if text.match?(%r{^(https?://)?(www\.)?(youtube\.com/watch\?v=|youtu\.be/)[\w-]+}) || text.include?('playlist?list=')
      DownloadWorker.perform_async(text, chat_id)
    else
      Telegram::Bot::Client.run(ENV['TELEGRAM_TOKEN']) do |bot|
        bot.api.send_message(chat_id: chat_id, text: 'Пожалуйста, отправьте ссылку на видео или плейлист YouTube.')
      end
    end
  end
  status 200
  body ''
end

get '/' do
  'Telegram bot is running.'
end

# Automatically set Telegram webhook if WEBHOOK_URL and TELEGRAM_TOKEN are provided
if ENV['WEBHOOK_URL'] && !ENV['WEBHOOK_URL'].empty? && ENV['TELEGRAM_TOKEN']
  webhook_url = ENV['WEBHOOK_URL'].chomp('/') + '/webhook'
  begin
    Telegram::Bot::Client.run(ENV['TELEGRAM_TOKEN']) do |bot|
      bot.api.setWebhook(url: webhook_url)
    end
    warn "Webhook set to #{webhook_url}"
  rescue StandardError => e
    warn "Failed to set Telegram webhook: #{e.message}"
  end
else
  warn 'WEBHOOK_URL or TELEGRAM_TOKEN not set; skipping Telegram webhook configuration.'
end