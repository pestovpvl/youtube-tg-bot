require 'faraday'
require 'fileutils'
require 'securerandom'

class TelegramFileDownloader
  DEFAULT_DOWNLOAD_TIMEOUT = 120
  DEFAULT_OPEN_TIMEOUT = 20

  def initialize(bot, token)
    @bot = bot
    @token = token
  end

  def download(file_id:, title: nil)
    dir = nil
    file = @bot.api.get_file(file_id: file_id)
    file_path = telegram_file_path(file)
    raise 'Telegram file path is missing' if file_path.to_s.strip.empty?

    dir = File.join('downloads', 'telegram_media', SecureRandom.hex(6))
    FileUtils.mkdir_p(dir)
    path = File.join(dir, "#{safe_basename(title || File.basename(file_path))}#{safe_extension(file_path)}")

    response = stream_to_file(file_url(file_path), path)
    unless response.success?
      FileUtils.rm_f(path)
      raise "Telegram file download failed: #{response.status}"
    end

    path
  rescue
    cleanup_directory(dir)
    raise
  end

  private

  def stream_to_file(url, path)
    File.open(path, 'wb') do |output|
      connection.get(url) do |request|
        request.options.on_data = proc do |chunk, _received_bytes|
          output.write(chunk)
        end
      end
    end
  end

  def connection
    @connection ||= Faraday.new do |faraday|
      faraday.options.timeout = env_integer('TELEGRAM_FILE_DOWNLOAD_TIMEOUT', DEFAULT_DOWNLOAD_TIMEOUT, min: 1)
      faraday.options.open_timeout = env_integer('TELEGRAM_FILE_DOWNLOAD_OPEN_TIMEOUT', DEFAULT_OPEN_TIMEOUT, min: 1)
    end
  end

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
    return 'telegram-file' if normalized.empty? || %w[. ..].include?(normalized)

    normalized[0, 80]
  end

  def safe_extension(file_path)
    ext = File.extname(file_path.to_s)
    ext.empty? ? '.bin' : ext
  end

  def cleanup_directory(dir)
    FileUtils.remove_entry(dir) if dir && File.exist?(dir)
  rescue => e
    warn "Failed to cleanup Telegram media download #{dir}: #{e.class}: #{e.message}"
  end

  def env_integer(name, default, min:)
    raw = ENV[name].to_s.strip
    value = raw.match?(/\A\d+\z/) ? raw.to_i : default
    [value, min].max
  end
end
