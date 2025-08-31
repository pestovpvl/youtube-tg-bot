#!/usr/bin/env ruby
require 'telegram/bot'
require 'faraday'
require 'securerandom'
require 'fileutils'
require 'open3'
require 'dotenv/load'
require 'uri'
require 'cgi'

TOKEN = ENV['TELEGRAM_TOKEN'] or abort 'TELEGRAM_TOKEN is not set'

class Downloader
  def initialize(text, out_dir)
    @text = text.to_s.strip
    @out_dir = File.expand_path(out_dir)
    FileUtils.mkdir_p(@out_dir)
  end

  def call
    url = extract_url(@text)
    return [:error, "Пожалуйста, отправьте правильную ссылку на плейлист или видео"] unless url

    if playlist?(url)
      q = URI.parse(url).query.to_s
      list = CGI.parse(q).fetch('list', [nil]).first
      return [:error, "Не найден параметр list в ссылке на плейлист"] unless list
      run(%W[yt-dlp -x --audio-format mp3 --yes-playlist -o #{@out_dir}/%(title)s.%(ext)s https://www.youtube.com/playlist?list=#{list}])
    else
      run(%W[yt-dlp -x --audio-format mp3 -o #{@out_dir}/%(title)s.%(ext)s #{url}])
    end
  end

  private

  def extract_url(text)
    text[%r{https?://\S+}]
  end

  def playlist?(url)
    uri = URI.parse(url)
    q = uri.query.to_s
    list = CGI.parse(q).fetch('list', [nil]).first
    list ||= url[/[?&]list=([^&#]+)/, 1] # optional fallback
    return true if list
    false
  rescue
    false
  end

  def run(cmd)
    puts "Running: #{cmd.join(' ')}"
    stdout, stderr, status = Open3.capture3(*cmd)
    return [:ok, @out_dir] if status.success?
    [:error, (stderr.empty? ? stdout : stderr)]
  end
end

class Sender
  def initialize(bot, chat_id, dir)
    @bot = bot
    @chat_id = chat_id
    @dir = File.expand_path(dir)
  end

  def call
    files = Dir.glob(File.join(@dir, '*.mp3'))
    return 0 if files.empty?

    sent = 0
    files.each do |path|
      title = File.basename(path, '.mp3')

      io = Faraday::UploadIO.new(path, 'audio/mpeg', "#{title}.mp3")
      @bot.api.send_audio(
        chat_id: @chat_id,
        audio: io,
        title: title,        # отображаемое название трека в Telegram
        caption: title       # подпись к сообщению (по желанию)
        # performer: 'YouTube' # можно добавить исполнителя, если хочешь
      )
      sent += 1
    end
    sent
  ensure
    FileUtils.rm_rf(@dir)
  end
end

Telegram::Bot::Client.run(TOKEN) do |bot|
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)
    chat_id = message.chat.id
    tmp_dir = File.join(Dir.home, "Desktop/youtube-mp3-2/tmp-#{SecureRandom.hex(4)}")

    bot.api.send_message(chat_id: chat_id, text: "Скачиваю аудио, подождите…")
    status, payload = Downloader.new(message.text, tmp_dir).call
    if status == :error
      bot.api.send_message(chat_id: chat_id, text: payload)
      FileUtils.rm_rf(tmp_dir)
      next
    end
    count = Sender.new(bot, chat_id, payload).call
    bot.api.send_message(chat_id: chat_id, text: count > 0 ? "Готово: #{count} трек(ов) отправлено." : "Не удалось найти MP3 файлы.")
  end
end


# chat_id = nil

# class OneFileDownloader
#   initialize(message)
#     @message = message
#   end

#   def handle_video
#     playlist_id = url.split("?list=")[1].split("&")[0]
#     cmd = ["yt-dlp", "--extract-audio", "--audio-format", "mp3", "--yes-playlist", "-o", "#{TMP_FOLDER}%(title)s.%(ext)s", "https://youtube.com/playlist?list=#{playlist_id}".strip]
#     puts "Running: #{cmd.join(' ')}"
#     stdout_str, stderr_str, status = Open3.capture3(*cmd)
#   end
# end


# class Downloader
#   def initialize(message, bot)
#     @message = message
#     @bot = bot
#   end

#   def handle_message
#     if @message.include?("youtube") && @message.include?("playlist") && @message.split(" ").size
#       PlayListDownloader.new(@message, @bot).handle_playlist
#     elsif message.include?("youtube") && message.split(" ").size
#       OneFileDownloader.new(@message, @bot).handle_video
#     else
#       bot.api.send_message(chat_id: chat_id, text: "Пожалуйста, отправьте правильную ссылку на плейлист или на видео")
#     end
#   end
# end


# abort 'TELEGRAM_TOKEN is not set' unless TOKEN

# def download_audio(url, chat_id)
#   filename = "audio_#{SecureRandom.hex(4)}.mp3"
#   cmd = ["yt-dlp", "--extract-audio", "--audio-format", "mp3", "-o", filename, url]

#   puts "Running: #{cmd.join(' ')}"
#   stdout_str, stderr_str, status = Open3.capture3(*cmd)

#   unless status.success?
#     puts "Download failed: #{stderr_str}"
#     return [nil, "Ошибка загрузки: #{stderr_str}"]
#   end

#   if File.exist?(filename)
#     [filename, nil]
#   else
#     [nil, "Файл не найден после загрузки"]
#   end
# end

# class FileSender
#   def initialize(bot, url)
#     @bot = bot
#     @url = url
#     @tmp_foulder = "~/Desktop/youtube-mp3-2/tmp#{SecureRandom.hex(4)}/"
#     @expanded_path = File.expand_path(@tmp_foulder)
#   end

#   if Dir.exist?(@expanded_path)
#     Dir.foreach(@expanded_path) do |filename|
#       next if filename == "." || filename == ".." # Skip . and ..
        
#       begin
#         @bot.api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(filename, 'audio/mpeg'))      
#       rescue
#         @bot.api.send_message(chat_id: chat_id, text: "Произошла ошибка")
#       ensure
#         FileUtils.rm_f(filename)
#       end
#     end
#   else
#     puts "Directory does not exist: #{expanded_path}"
#   end
# end

# # Telegram::Bot::Client.run(TOKEN) do |bot|
# #   bot.listen do |message|
# #     next unless message.is_a?(Telegram::Bot::Types::Message)
# #     chat_id = message.chat.id
# #     text = message.text&.strip
# #     Downloader.new(text, bot)
# #   end
# #   # bot.listen do |message|
# #   #   next unless message.is_a?(Telegram::Bot::Types::Message)
# #   #   chat_id = message.chat.id
# #   #   text = message.text&.strip

# #   #   if text&.match?(%r{^(https?://)?(www\.)?(youtube\.com/watch\?v=|youtu\.be/)[\w-]+}) || text&.include?('playlist?list=')
# #   #     bot.api.send_message(chat_id: chat_id, text: "🔄 Загружаю аудио...")

# #   #     filename, error = download_audio(text, chat_id)

# #   #     if error
# #   #       bot.api.send_message(chat_id: chat_id, text: error)
# #   #     else
# #   #       bot.api.send_audio(chat_id: chat_id, audio: Faraday::UploadIO.new(filename, 'audio/mpeg'))
# #   #       FileUtils.rm_f(filename)
# #   #     end
# #   #   else
# #   #     bot.api.send_message(chat_id: chat_id, text: "❗ Пожалуйста, отправьте ссылку на YouTube видео или плейлист.")
# #   #   end
# #   # end
# # end