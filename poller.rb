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

TOKEN = ENV['TELEGRAM_TOKEN'] or abort 'TELEGRAM_TOKEN is not set'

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
      responder.send(:text, "✅ Получена ссылка на #{kind}")
      links = ArrOfLinksGenerator.call(message.text)
      downloader.call(links)
    when :error
      responder.send(:text, "❌ Пожалуйста, пришлите ссылку на видео или плейлист YouTube")
    end
  end
end