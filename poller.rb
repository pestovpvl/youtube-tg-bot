#!/usr/bin/env ruby
require 'telegram/bot'
require 'faraday'
require 'securerandom'
require 'fileutils'
require 'open3'
require 'dotenv/load'
require 'uri'
require 'cgi'
require 'tempfile'
require 'pry' if ENV['DEV']
require 'ffmpeg'
require 'streamio-ffmpeg'

TOKEN = ENV['TELEGRAM_TOKEN'] or abort 'TELEGRAM_TOKEN is not set'

class TelegramLimtAdjuster
  def initialize(file, bot, chat_id)
    @file = file
    @bot = bot
    @chat_id = chat_id
  end

  def call
    mediaConverter = FFMPEG::Movie.new(@file)
    if mediaConverter.size > 51276224
      orig_file_path = @file.split("/")[0..2].join("/") + "/"
      orig_file_name = @file.split("/")[3..4].join("/")
      old_file_name = orig_file_path + "old__" + orig_file_name

      File.rename(@file, old_file_name)

      output_file_path = orig_file_path + orig_file_name
      duration = mediaConverter.duration
      
      target_file_size_bytes = 51276224
      target_bitrate_bps = (target_file_size_bytes * 8) / duration
      target_bitrate_kbps = target_bitrate_bps / 1000

      options = {
        audio_codec: 'libmp3lame',
        audio_bitrate: target_bitrate_kbps, # Bitrate in kilobits per second (kb/s)
        audio_sample_rate: 44100 # Sample rate in Hz
      }

      @bot.api.send_message(chat_id: @chat_id, text: "🤔 Кажется, это видео довольно длинное...")
      @bot.api.send_message(chat_id: @chat_id, text: "💡 Я сделаю звук более низкого качества, чтобы Телеграм разрешил отправить его тебе!")
      progress_message = @bot.api.send_message(chat_id: @chat_id, text: "Прогресс: 0%")
      # Transcode the file.
      last_text = nil
        FFMPEG::Movie.new(old_file_name).transcode(output_file_path, options) do |progress|
          percent = (progress * 100).round(1) rescue 0
          total_bars = 10
          filled_bars = (percent / (100.0 / total_bars)).round
          bar = "🟩" * filled_bars + "⬜" * (total_bars - filled_bars)
          
          text = "Прогресс: #{bar} #{percent}%"
          
          if text != last_text
            @bot.api.edit_message_text(
              chat_id: @chat_id,
              message_id: progress_message.message_id,
              text: text
            )
            last_text = text
          end
        end
    end
  end
end

class Downloader
  def initialize(bot, chat_id)
    @bot = bot
    @chat_id = chat_id
  end
  def call(links)
    links.each do |link|
      begin
        tmp_dir = "tmp-#{SecureRandom.hex(4)}"
        # Include extractor args to force Android client to avoid SABR streaming issues on YouTube
        send_audio(
          @bot,
          @chat_id,
          tmp_dir,
          self.run(
            %W[
              yt-dlp
              --extractor-args
              youtube:player_client=android
              -x
              --audio-format
              mp3
              -o
              downloads/#{tmp_dir}/%(title)s.%(ext)s
              #{link}
            ]
          )
        )
      ensure
        # remove the directory.
        begin 
          FileUtils.remove_entry "./downloads/#{tmp_dir}"
        rescue => e 
          puts "Dir doesn't exits"
        end
      end
    end
  end

  private

  def run(cmd)
    stdout, stderr, status = Open3.capture3(*cmd)

    if status.success?
      # Записываем stdout (MP3 бинарные данные) во временный файл
      file = Tempfile.new(['track', '.mp3'])
      file.binmode
      file.write(stdout)
      file.rewind
      return [:ok, file]   # возвращаем Tempfile
    else
      return [:error, (stderr.empty? ? stdout : stderr)]
    end
  end

  def send_audio(bot, chat_id, tmp_dir, status_and_payload)
    begin
      status, payload = status_and_payload
      files = Dir.glob("./downloads/#{tmp_dir}/*.mp3")
      file_path = files.first

      TelegramLimtAdjuster.new(file_path, bot, chat_id).call
      title = File.basename(file_path, '.mp3')
      io = Faraday::UploadIO.new(file_path, 'audio/mpeg', "#{title}.mp3")

      if status == :ok
        bot.api.send_audio(
          chat_id: chat_id,
          audio: io,
          title: title,        # отображаемое название трека в Telegram
          caption: title       # подпись к сообщению (по желанию)
          # performer: 'YouTube' # можно добавить исполнителя, если хочешь
        )
      else
        bot.api.send_message(chat_id: chat_id, text: "Ошибка: #{payload}")
      end
    rescue => e
      puts ">>> #{e}"
    end
  end
end

class UrlParser
  def self.call(text)
    url = text[%r{https?://\S+}]
    return :error unless url

    uri = URI.parse(url)

    if uri.query&.include?("list=")
      :playlist
    elsif uri.host&.include?("youtube.com") || uri.host&.include?("youtu.be")
      :video
    else
      :error
    end
  rescue
    :error
  end
end

class Responder
  def initialize(bot, chat_id)
    @bot = bot
    @chat_id = chat_id
  end

  def send(type, payload)
    case type
    when :text
      @bot.api.send_message(chat_id: @chat_id, text: payload)
    when :photo
      @bot.api.send_photo(chat_id: @chat_id, photo: payload)
    when :document
      @bot.api.send_document(chat_id: @chat_id, document: payload)
    when :audio
      @bot.api.send_audio(chat_id: @chat_id, audio: payload)
    else
      raise ArgumentError, "Unsupported type: #{type}"
    end
  end
end

class ArrOfLinksGenerator
  def self.call(message)
    new(message).call
  end

  def initialize(message)
    @message = message
  end

  def call
    if @message.include?('playlist')
      urls = []
      stdout, stderr, status = Open3.capture3("yt-dlp", "--flat-playlist", "--get-id", @message)
      if status.success?
        links = stdout.split("\n").map { |id| "https://youtu.be/#{id}" }
      end
    else
      return [@message]
    end
  end
end

Telegram::Bot::Client.run(TOKEN) do |bot|
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)
    chat_id = message.chat.id

    responder = Responder.new(bot, chat_id)
    downloader = Downloader.new(bot, chat_id)

    case (kind = UrlParser.call(message.text))
    when :video, :playlist
      responder.send(:text, "✅ Ссылка на #{kind} получена. ⏬ Начинаю скачивание...")
      responder.send(:text, "Я отправлю файл, как только он будет готов.")
      
      links = ArrOfLinksGenerator.call(message.text)
      downloader.call(links)
    when :error
      responder.send(:text, "❌ Пожалуйста, пришлите ссылку на видео или плейлист YouTube")
    end
  end
end