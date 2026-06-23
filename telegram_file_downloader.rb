require 'faraday'
require 'fileutils'
require 'securerandom'

class TelegramFileDownloader
  def initialize(bot, token)
    @bot = bot
    @token = token
  end

  def download(file_id:, title: nil)
    file = @bot.api.get_file(file_id: file_id)
    file_path = telegram_file_path(file)
    raise 'Telegram file path is missing' if file_path.to_s.strip.empty?

    response = Faraday.get(file_url(file_path))
    raise "Telegram file download failed: #{response.status}" unless response.success?

    dir = File.join('downloads', 'telegram_media', SecureRandom.hex(6))
    FileUtils.mkdir_p(dir)
    path = File.join(dir, "#{safe_basename(title || File.basename(file_path))}#{safe_extension(file_path)}")
    File.binwrite(path, response.body)
    path
  end

  private

  def telegram_file_path(file)
    return file.file_path if file.respond_to?(:file_path)
    return file['file_path'] if file.respond_to?(:[])

    nil
  end

  def file_url(file_path)
    "https://api.telegram.org/file/bot#{@token}/#{file_path}"
  end

  def safe_basename(value)
    basename = File.basename(value.to_s, File.extname(value.to_s))
    normalized = basename.gsub(/[^0-9A-Za-z._-]+/, '-').gsub(/\A-+|-+\z/, '')
    normalized.empty? ? 'telegram-file' : normalized[0, 80]
  end

  def safe_extension(file_path)
    ext = File.extname(file_path.to_s)
    ext.empty? ? '.bin' : ext
  end
end
