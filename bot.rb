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

  def perform(video_url, chat_id)
    token = ENV['TELEGRAM_TOKEN']
    # Notify user
    Telegram::Bot::Client.run(token) do |bot|
      bot.api.send_message(chat_id: chat_id, text: 'Начинаю загрузку аудио...')
    end

    # Prepare temporary directory
    tmp_dir = '/tmp'
    FileUtils.mkdir_p(tmp_dir)
    id = SecureRandom.uuid
    # Prepare template and download arguments (support single video and playlist)
    playlist = video_url.include?('playlist?list=')
    if playlist
      output_template = File.join(tmp_dir, "#{id}_%(playlist_index)s.%(ext)s")
    else
      output_template = File.join(tmp_dir, "#{id}.%(ext)s")
    end
    args = ['yt-dlp', '-x', '--audio-format', 'mp3', '-o', output_template]
    args << '--yes-playlist' if playlist
    args << video_url
    system(*args)

    # Collect downloaded files
    files = if playlist
              Dir.glob(File.join(tmp_dir, "#{id}_*.mp3")).sort
            else
              file = Dir.glob(File.join(tmp_dir, "#{id}.*")).first
              file && File.exist?(file) ? [file] : []
            end

    if files.empty?
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.send_message(chat_id: chat_id, text: 'Не удалось скачать аудио.')
      end
    else
      max_size = 50 * 1024 * 1024 # 50 MB
      bitrates = %w[64k 48k 32k 16k]
      files.each do |file|
        size = File.size(file)
        if size > max_size
          mb_orig = (size.to_f / (1024 * 1024)).round(1)
          Telegram::Bot::Client.run(token) do |bot|
            bot.api.send_message(chat_id: chat_id, text: "Файл #{File.basename(file)} (#{mb_orig} MB) слишком большой. Попытка конвертировать...")
          end
          sent = false
          last_size = nil
          bitrates.each do |br|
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
              msg = "Даже после конвертации размер #{mb_low} MB превышает лимит 50 MB для файла #{File.basename(file)}."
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
        File.delete(file)
      end
    end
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