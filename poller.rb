#!/usr/bin/env ruby
require 'telegram/bot'
require 'faraday'
require 'securerandom'
require 'fileutils'
require 'open3'
require 'dotenv/load'
require 'uri'
require 'cgi'
require 'tmpdir'
require 'shellwords'

TOKEN = ENV['TELEGRAM_TOKEN'] or abort 'TELEGRAM_TOKEN is not set'

# ----------------------------
# 1. UrlParser: извлекает и понимает URL
# ----------------------------
class UrlParser
  def self.extract(text)
    url = text.to_s[%r{https?://\S+}]
    url ? URI.parse(url) : nil
  rescue
    nil
  end

  def self.playlist_id(uri)
    return nil unless uri&.query
    CGI.parse(uri.query).fetch('list', [nil]).first
  end
end

# ----------------------------
# 2. YtDlpRunner: работает с yt-dlp
# ----------------------------
class YtDlpRunner
  def initialize(output_dir)
    @output_dir = output_dir
    FileUtils.mkdir_p(@output_dir)
  end

  def download_video(url)
    run(%W[yt-dlp -x --audio-format mp3 -i -o #{@output_dir}/%(title)s.%(ext)s #{url}])
  end

  def download_playlist(list_id)
    run(%W[yt-dlp -x --audio-format mp3 --yes-playlist -i -o #{@output_dir}/%(title)s.%(ext)s https://www.youtube.com/playlist?list=#{list_id}])
  end

  private

  def run(cmd)
    stdout, stderr, status = Open3.capture3(*cmd)

    files = Dir.glob(File.join(@output_dir, '*.mp3'))
    skipped = stderr.scan(/Video unavailable/).size +
              stderr.scan(/unavailable videos are hidden/).size

    if !files.empty?
      return [:ok, { dir: @output_dir, count: files.count, skipped: skipped }]
    end

    [:error, (stderr.empty? ? stdout : stderr)]
  end
end

# ----------------------------
# 3. FileStorage: управляет временными файлами
# ----------------------------
class FileStorage
  def self.tmp_dir
    File.join(Dir.tmpdir, "yt-mp3-#{SecureRandom.hex(4)}")
  end

  def self.cleanup(dir)
    FileUtils.rm_rf(dir) if dir && Dir.exist?(dir)
  end
end

# ----------------------------
# 4. AudioCompressor: ужимает большие файлы
# ----------------------------
class AudioCompressor
  MAX_SIZE_MB = 49 # Telegram API лимит ~50 MB

  # Возвращает [путь, сообщение]
  def self.ensure_fit(path)
    size_mb = File.size(path).to_f / (1024 * 1024)
    return [path, nil] if size_mb <= MAX_SIZE_MB

    compressed = path.sub(/\.mp3$/, '_compressed.mp3')
    system("ffmpeg -y -i #{Shellwords.escape(path)} -b:a 128k #{Shellwords.escape(compressed)}")

    final_size = File.size(compressed).to_f / (1024 * 1024)
    if final_size > MAX_SIZE_MB
      # если даже после 128k не влезает → ужать до 96k
      system("ffmpeg -y -i #{Shellwords.escape(compressed)} -b:a 96k #{Shellwords.escape(compressed)}")
      return [compressed, "Файл был слишком большим (#{size_mb.round(1)} MB) и ужат до 96k."]
    end

    [compressed, "Файл был слишком большим (#{size_mb.round(1)} MB) и ужат до 128k."]
  end
end

# ----------------------------
# 5. TelegramSender: отправляет аудио
# ----------------------------
class TelegramSender
  def initialize(bot, chat_id)
    @bot = bot
    @chat_id = chat_id
  end

  def send_audios_from(dir)
    files = Dir.glob(File.join(dir, '*.mp3'))
    return 0 if files.empty?

    files.each do |path|
      safe_path, note = AudioCompressor.ensure_fit(path)
      title = File.basename(safe_path, '.mp3')

      io = Faraday::UploadIO.new(safe_path, 'audio/mpeg', "#{title}.mp3")
      @bot.api.send_audio(
        chat_id: @chat_id,
        audio: io,
        title: title,
        caption: [title, note].compact.join("\n") # 👈 подпись включает уведомление
      )
    end

    files.count
  ensure
    FileStorage.cleanup(dir)
  end
end

# ----------------------------
# 6. Orchestrator: связывает все шаги
# ----------------------------
class DownloadAndSendService
  def initialize(bot, chat_id, text)
    @bot = bot
    @chat_id = chat_id
    @text = text
  end

  def call
    uri = UrlParser.extract(@text)
    return error("Пожалуйста, отправьте правильную ссылку") unless uri

    out_dir = FileStorage.tmp_dir
    runner = YtDlpRunner.new(out_dir)

    if (list_id = UrlParser.playlist_id(uri))
      status, payload = runner.download_playlist(list_id)
    else
      status, payload = runner.download_video(uri.to_s)
    end

    return error(payload) if status == :error

    count = TelegramSender.new(@bot, @chat_id).send_audios_from(payload[:dir])
    success(count, payload[:skipped])
  end

  private

  def error(msg)
    @bot.api.send_message(chat_id: @chat_id, text: msg)
  end

  def success(count, skipped)
    msg = "Готово: #{count} трек(ов) отправлено."
    msg << " Пропущено: #{skipped}." if skipped > 0
    @bot.api.send_message(chat_id: @chat_id, text: msg)
  end
end

# ----------------------------
# 7. Запуск бота
# ----------------------------
Telegram::Bot::Client.run(TOKEN) do |bot|
  bot.listen do |message|
    next unless message.is_a?(Telegram::Bot::Types::Message)

    bot.api.send_message(chat_id: message.chat.id, text: "Скачиваю аудио, подождите…")
    DownloadAndSendService.new(bot, message.chat.id, message.text).call
  end
end
