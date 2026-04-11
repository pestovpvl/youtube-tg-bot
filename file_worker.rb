require 'streamio-ffmpeg'
require 'telegram/bot'
require 'open3'
require 'fileutils'
require_relative 'locales'
require_relative 'telegram_utils'

class FileWorker
  # Telegram Bot API lists audio upload limit as 50MB (decimal). Use a small margin to avoid edge rejections.
  # This is the hard upload guard used when deciding whether audio can be sent as a single file.
  MAX_UPLOAD_BYTES = 48 * 1024 * 1024
  # Preferred chunk size for split_if_needed; files above this are split even when below MAX_UPLOAD_BYTES.
  MAX_PART_BYTES = 15 * 1024 * 1024

  def initialize(file, bot, chat_id, message)
    @file = file
    @bot = bot
    @chat_id = chat_id
    @message = message
  end

  def process
    split_if_needed(@file)
  end

  private

  def split_if_needed(file, notify: true)
    size = File.size(file)

    return [file] if size <= MAX_PART_BYTES

    media_info = FFMPEG::Movie.new(file)
    duration = media_info.duration

    return [file] if duration.to_f <= 0

    parts = (size.to_f / MAX_PART_BYTES).ceil
    return [file] if parts <= 1

    send_chunking_notice(parts) if notify

    segment_time = [(duration / parts.to_f).ceil, 1].max
    output_pattern = build_output_pattern(file)

    parts_files = try_segment(file, segment_time, output_pattern)
    if parts_files.empty?
      warn "Segmentation produced no parts for #{file}, returning original." if File.exist?(file)
      return File.exist?(file) ? [file] : []
    end

    begin
      File.delete(file)
    rescue => e
      warn "Failed to delete original file #{file}: #{e}"
    end

    duration_cache = {}

    parts_files.flat_map do |part_file|
      next part_file if File.size(part_file) <= MAX_PART_BYTES

      part_duration = duration_cache[part_file] ||= FFMPEG::Movie.new(part_file).duration
      if part_duration.to_f <= 1
        warn "Cannot split #{part_file} below size limit; duration too short."
        part_file
      else
        split_if_needed(part_file, notify: false)
      end
    end
  rescue => e
    warn "Splitting failed: #{e}"
    File.exist?(file) ? [file] : []
  end

  # Notify user that a file will be split into multiple parts.
  def send_chunking_notice(parts)
    success = TelegramUtils.send_message_with_retry(@bot.api, @chat_id, t(@message, :splitting_audio, parts))
    warn 'Cannot send chunking notice' unless success
  end

  def build_output_pattern(file)
    ext = File.extname(file)
    base = ext.empty? ? File.basename(file) : File.basename(file, ext)
    chosen_ext = ext.empty? ? '.mp3' : ext
    File.join(File.dirname(file), "#{base}_part_%02d#{chosen_ext}")
  end

  def segment_file(file, segment_time, output_pattern)
    _out, err, status = Open3.capture3(
      FFMPEG.ffmpeg_binary, '-y', '-i', file,
      '-f', 'segment',
      '-segment_time', segment_time.to_s,
      '-reset_timestamps', '1',
      '-c', 'copy',
      output_pattern
    )

    unless status.success?
      warn "Segmenting failed: #{err}"
      return false
    end

    true
  end

  def segment_outputs(output_pattern)
    dir = File.dirname(output_pattern)
    ext = File.extname(output_pattern)
    basename_with_placeholder = File.basename(output_pattern, ext)
    escaped_base = Regexp.escape(basename_with_placeholder).gsub('%02d', '\\d{2}')
    regex = /\A#{escaped_base}#{Regexp.escape(ext)}\z/

    Dir.children(dir)
       .grep(regex)
       .map { |name| File.join(dir, name) }
       .sort
       .reverse
  rescue Errno::ENOENT
    []
  end

  def segment_file_reencode(file, segment_time, output_pattern)
    _out, err, status = Open3.capture3(
      FFMPEG.ffmpeg_binary, '-y', '-i', file,
      '-f', 'segment',
      '-segment_time', segment_time.to_s,
      '-reset_timestamps', '1',
      '-vn',
      '-acodec', 'libmp3lame',
      '-b:a', '128k',
      '-ar', '44100',
      '-ac', '2',
      output_pattern
    )

    unless status.success?
      warn "Segmenting with re-encode failed: #{err}"
      return false
    end

    true
  end

  def try_segment(file, segment_time, output_pattern)
    parts_files = []

    if segment_file(file, segment_time, output_pattern)
      parts_files = segment_outputs(output_pattern)
    end

    return parts_files unless parts_files.empty?

    warn "No parts created with stream copy for #{file}, retrying with re-encode."
    segment_outputs(output_pattern).each { |f| FileUtils.rm_f(f) }

    if segment_file_reencode(file, segment_time, output_pattern)
      parts_files = segment_outputs(output_pattern)
    end

    parts_files
  end
end
