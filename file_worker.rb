require 'streamio-ffmpeg'
require 'telegram/bot'
require 'open3'
require_relative 'locales'

class FileWorker
  MAX_UPLOAD_BYTES = 20 * 1024 * 1024

  def initialize(file, bot, chat_id, message)
    @file = file
    @bot = bot
    @chat_id = chat_id
    @message = message
  end

  def process
    split_if_needed(@file)
  end

  alias compress process

  private

  def split_if_needed(file, notify: true)
    size = File.size(file)
    return [file] if size <= MAX_UPLOAD_BYTES

    media_converter = FFMPEG::Movie.new(file)
    duration = media_converter.duration
    return [file] if duration.to_f <= 0

    parts = (size.to_f / MAX_UPLOAD_BYTES).ceil
    return [file] if parts <= 1

    send_chunking_notice(parts) if notify

    segment_time = [(duration / parts.to_f).ceil, 1].max
    output_pattern = File.join(File.dirname(file), "#{File.basename(file, '.mp3')}_part_%02d.mp3")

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
      return [file]
    end

    parts_files = Dir[output_pattern.gsub('%02d', '*')].sort.reverse
    File.delete(file) rescue nil
    return [file] if parts_files.empty?

    parts_files.flat_map do |part_file|
      next part_file if File.size(part_file) <= MAX_UPLOAD_BYTES

      part_duration = FFMPEG::Movie.new(part_file).duration
      if part_duration.to_f <= 1
        warn "Cannot split #{part_file} below size limit; duration too short."
        part_file
      else
        split_if_needed(part_file, notify: false)
      end
    end
  rescue => e
    warn "Splitting failed: #{e}"
    [file]
  end

  def send_chunking_notice(parts)
    @bot.api.send_message(chat_id: @chat_id, text: t(@message, :splitting_audio, parts))
  rescue => e
    warn "Cannot send chunking notice: #{e}"
  end
end
