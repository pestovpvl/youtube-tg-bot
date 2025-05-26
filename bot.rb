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
    output_template = File.join(tmp_dir, "#{id}.%(ext)s")

    # Download audio via yt-dlp
    system('yt-dlp', '-x', '--audio-format', 'mp3', '-o', output_template, video_url)

    # Locate the downloaded file
    file = Dir.glob(File.join(tmp_dir, "#{id}.*")).first
    if file && File.exist?(file)
      size = File.size(file)
      max_size = 50 * 1024 * 1024  # 50 MB
      if size > max_size
        mb = (size.to_f / (1024 * 1024)).round(1)
        Telegram::Bot::Client.run(token) do |bot|
          bot.api.send_message(chat_id: chat_id, text: "Файл слишком большой (#{mb} MB). Пробую конвертировать в более низком качестве...")
        end

        lower_file = File.join(tmp_dir, "#{id}_low.mp3")
        # Re-encode at lower bitrate (64k)
        if system('ffmpeg', '-i', file, '-b:a', '64k', '-y', lower_file)
          if File.exist?(lower_file)
            low_size = File.size(lower_file)
            if low_size <= max_size
              Telegram::Bot::Client.run(token) do |bot|
                bot.api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(lower_file, 'audio/mpeg'))
              end
            else
              mb_low = (low_size.to_f / (1024 * 1024)).round(1)
              Telegram::Bot::Client.run(token) do |bot|
                bot.api.send_message(chat_id: chat_id, text: "Даже после конвертации размер #{mb_low} MB превышает лимит 50 MB.")
              end
            end
          else
            Telegram::Bot::Client.run(token) do |bot|
              bot.api.send_message(chat_id: chat_id, text: 'Не удалось получить конвертированный файл.')
            end
          end
        else
          Telegram::Bot::Client.run(token) do |bot|
            bot.api.send_message(chat_id: chat_id, text: 'Не удалось переконвертировать аудио.')
          end
        end

        File.delete(lower_file) if File.exist?(lower_file)
      else
        # Send audio to user
        Telegram::Bot::Client.run(token) do |bot|
          bot.api.send_audio(
            chat_id: chat_id,
            audio: Faraday::UploadIO.new(file, 'audio/mpeg')
          )
        end
      end
      # Clean up temp file
      File.delete(file)
    else
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.send_message(chat_id: chat_id, text: 'Не удалось скачать аудио.')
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
    if text.match?(%r{^(https?://)?(www\.)?(youtube\.com/watch\?v=|youtu\.be/)[\w-]+})
      DownloadWorker.perform_async(text, chat_id)
    else
      Telegram::Bot::Client.run(ENV['TELEGRAM_TOKEN']) do |bot|
        bot.api.send_message(chat_id: chat_id, text: 'Пожалуйста, отправьте ссылку на видео YouTube.')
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