#!/usr/bin/env ruby
require 'sinatra'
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

    # Locate downloaded file
    file = Dir.glob(File.join(tmp_dir, "#{id}.*")).first
    if file && File.exist?(file)
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.send_audio(
          chat_id: chat_id,
          audio: Faraday::UploadIO.new(file, 'audio/mpeg')
        )
      end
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

if __FILE__ == $0
  # Optionally set Telegram webhook if WEBHOOK_URL is provided
  if ENV['WEBHOOK_URL'] && !ENV['WEBHOOK_URL'].empty?
    begin
      token = ENV['TELEGRAM_TOKEN']
      webhook_url = ENV['WEBHOOK_URL'].chomp('/') + '/webhook'
      Telegram::Bot::Client.run(token) do |bot|
        bot.api.setWebhook(url: webhook_url)
      end
      puts "Webhook set to #{webhook_url}"
    rescue StandardError => e
      warn "Failed to set Telegram webhook: #{e.message}"
    end
  else
    warn 'WEBHOOK_URL not set or empty; skipping Telegram webhook configuration.'
  end
  # Start the Sinatra application
  Sinatra::Application.run!
end