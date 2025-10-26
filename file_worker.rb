require 'streamio-ffmpeg'
require 'telegram/bot'
require_relative 'locales'

class FileWorker
  def initialize(file, bot, chat_id, message)
    @file = file
    @bot = bot
    @chat_id = chat_id
    @message = message
  end

  def compress
    mediaConverter = FFMPEG::Movie.new(@file)
    if mediaConverter.size > 41276224
      orig_file_path = @file.split("/")[0...2].join("/") + "/"
      orig_file_name = @file.split("/")[2..4].join("/")
      old_file_name = orig_file_path + "old__" + orig_file_name

      File.rename(@file, old_file_name)

      output_file_path = orig_file_path + orig_file_name
      duration = mediaConverter.duration
      
      target_file_size_bytes = 51276224
      target_bitrate_bps = (target_file_size_bytes * 8) / duration
      target_bitrate_kbps = target_bitrate_bps / 1000

      options = {
        audio_codec: 'libmp3lame',
        audio_bitrate: target_bitrate_kbps.to_i, # Bitrate in kilobits per second (kb/s)
        audio_sample_rate: 44100 # Sample rate in Hz
      }

      @bot.api.send_message(chat_id: @chat_id, text: "#{t(@message, :long_video_message)}")
      @bot.api.send_message(chat_id: @chat_id, text: "#{t(@message, :lets_convert_message)}")
      progress_message = @bot.api.send_message(chat_id: @chat_id, text: "#{t(@message, :progress)}: 0%")
      # Transcode the file.
      last_text = nil
        FFMPEG::Movie.new(old_file_name).transcode(output_file_path, options) do |progress|
          percent = (progress * 100).round(1) rescue 0
          total_bars = 10
          filled_bars = (percent / (100.0 / total_bars)).round
          bar = "🟩" * filled_bars + "⬜" * (total_bars - filled_bars)
          
          text = "#{t(@message, :progress)} #{bar} #{percent}%"
          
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
