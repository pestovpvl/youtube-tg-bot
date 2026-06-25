require 'fileutils'
require 'json'
require 'net/http'
require 'open3'
require 'securerandom'
require 'streamio-ffmpeg'
require 'uri'

class AudioTranscriptionService
  DEFAULT_MODEL = 'gpt-4o-transcribe'
  DEFAULT_BITRATE = '64k'
  DEFAULT_SEGMENT_SECONDS = 600
  DEFAULT_MAX_UPLOAD_BYTES = 24 * 1024 * 1024
  SILENCE_REMOVE_FILTER = 'silenceremove=start_periods=1:start_duration=0.3:start_threshold=-40dB:stop_periods=-1:stop_duration=0.7:stop_threshold=-40dB'

  attr_reader :last_part_count

  def initialize(api_key: ENV['OPENAI_API_KEY'], model: ENV['OPENAI_TRANSCRIBE_MODEL'])
    @api_key = api_key.to_s.strip
    @model = present_or_default(model, DEFAULT_MODEL)
    @bitrate = present_or_default(ENV['TRANSCRIPTION_AUDIO_BITRATE'], DEFAULT_BITRATE)
    @segment_seconds = env_integer('TRANSCRIPTION_SEGMENT_SECONDS', DEFAULT_SEGMENT_SECONDS, min: 60)
    @max_upload_bytes = env_integer('TRANSCRIPTION_MAX_UPLOAD_BYTES', DEFAULT_MAX_UPLOAD_BYTES, min: 1_000_000)
    @last_part_count = 0
  end

  def configured?
    !@api_key.empty?
  end

  def transcribe_file(path, prompt: nil, progress: nil)
    raise 'OPENAI_API_KEY is not configured' unless configured?
    raise "Audio file does not exist: #{safe_text(path)}" unless File.exist?(path)

    dir = File.join('downloads', 'transcriptions', SecureRandom.hex(6))
    FileUtils.mkdir_p(dir)

    prepared = prepare_audio(path, dir)
    parts = split_if_needed(prepared, dir)
    @last_part_count = parts.size

    parts.each_with_index.map do |part, index|
      progress&.call(index + 1, parts.size)
      transcribe_part(part, prompt: prompt, part_index: index + 1, total_parts: parts.size)
    end.join("\n\n").strip
  ensure
    cleanup_dir(dir)
  end

  private

  def prepare_audio(path, dir)
    output = File.join(dir, 'prepared.mp3')
    args = [
      FFMPEG.ffmpeg_binary, '-y',
      '-i', path,
      '-vn',
      '-af', SILENCE_REMOVE_FILTER,
      '-ar', '44100',
      '-ac', '1',
      '-b:a', @bitrate,
      output
    ]

    return output if run_ffmpeg(args, 'audio preparation with silence removal')

    fallback_args = [
      FFMPEG.ffmpeg_binary, '-y',
      '-i', path,
      '-vn',
      '-ar', '44100',
      '-ac', '1',
      '-b:a', @bitrate,
      output
    ]

    return output if run_ffmpeg(fallback_args, 'audio preparation fallback')

    path
  end

  def split_if_needed(path, dir)
    return [path] if File.size(path) <= @max_upload_bytes

    pattern = File.join(dir, 'part_%03d.mp3')
    args = [
      FFMPEG.ffmpeg_binary, '-y',
      '-i', path,
      '-f', 'segment',
      '-segment_time', @segment_seconds.to_s,
      '-reset_timestamps', '1',
      '-c', 'copy',
      pattern
    ]

    unless run_ffmpeg(args, 'audio segmentation')
      raise "Could not segment audio below #{@max_upload_bytes} bytes"
    end

    parts = Dir.glob(File.join(dir, 'part_*.mp3')).sort
    raise 'Audio segmentation produced no parts' if parts.empty?

    oversized = parts.select { |part| File.size(part) > @max_upload_bytes }
    raise "Segmented audio still has oversized parts: #{oversized.map { |part| File.basename(part) }.join(', ')}" unless oversized.empty?

    parts
  end

  def transcribe_part(path, prompt:, part_index:, total_parts:)
    uri = URI('https://api.openai.com/v1/audio/transcriptions')
    boundary = "----ruby-openai-#{SecureRandom.hex(12)}"
    body = multipart_body(
      boundary,
      fields: transcription_fields(prompt, part_index, total_parts),
      file_path: path
    )

    request = Net::HTTP::Post.new(uri)
    request['Authorization'] = "Bearer #{@api_key}"
    request['Content-Type'] = "multipart/form-data; boundary=#{boundary}"
    request.body = body

    response = Net::HTTP.start(
      uri.hostname,
      uri.port,
      use_ssl: true,
      open_timeout: env_integer('OPENAI_OPEN_TIMEOUT', 20, min: 1),
      read_timeout: env_integer('OPENAI_TIMEOUT', 120, min: 1)
    ) { |http| http.request(request) }

    unless response.is_a?(Net::HTTPSuccess)
      raise "OpenAI transcription failed: #{response.code} #{response.body.to_s[0, 500]}"
    end

    parse_transcription_response(response.body)
  end

  def transcription_fields(prompt, part_index, total_parts)
    fields = {
      'model' => @model,
      'response_format' => 'text'
    }
    context = [
      prompt,
      total_parts > 1 ? "This is part #{part_index} of #{total_parts}. Preserve continuity with adjacent parts." : nil
    ].compact.join("\n")
    fields['prompt'] = context unless context.empty?
    fields
  end

  def multipart_body(boundary, fields:, file_path:)
    body = String.new(encoding: Encoding::BINARY)
    fields.each do |name, value|
      body << "--#{boundary}\r\n".b
      body << "Content-Disposition: form-data; name=\"#{name}\"\r\n\r\n".b
      body << "#{value}\r\n".b
    end
    body << "--#{boundary}\r\n".b
    body << "Content-Disposition: form-data; name=\"file\"; filename=\"#{File.basename(file_path)}\"\r\n".b
    body << "Content-Type: audio/mpeg\r\n\r\n".b
    body << File.binread(file_path)
    body << "\r\n--#{boundary}--\r\n".b
    body
  end

  def parse_transcription_response(body)
    parsed = JSON.parse(body)
    parsed['text'].to_s.strip
  rescue JSON::ParserError
    body.to_s.strip
  end

  def run_ffmpeg(args, label)
    _out, err, status = Open3.capture3(*args)
    unless status.success?
      warn "ffmpeg #{safe_text(label)} failed: #{safe_text(err)}"
      return false
    end
    true
  rescue Errno::ENOENT => e
    warn "ffmpeg #{safe_text(label)} unavailable: #{safe_text(e.message)}"
    false
  end

  def env_integer(name, default, min:)
    raw = ENV[name]&.strip
    value = raw && raw.match?(/\A\d+\z/) ? raw.to_i : default
    [value, min].max
  end

  def present_or_default(value, default)
    value.to_s.strip.empty? ? default : value.to_s.strip
  end

  def cleanup_dir(dir)
    return unless dir && File.exist?(dir)

    FileUtils.remove_entry(dir)
  rescue => e
    warn "Failed to remove transcription directory #{safe_text(dir)}: #{e.class}: #{safe_text(e.message)}"
  end

  def safe_text(value)
    text = value.to_s
    return text if text.encoding == Encoding::UTF_8 && text.valid_encoding?

    candidate = text.dup
    if candidate.encoding == Encoding::ASCII_8BIT || candidate.encoding == Encoding::BINARY
      candidate.force_encoding(Encoding::UTF_8)
      return candidate if candidate.valid_encoding?

      return candidate.scrub('?')
    end

    candidate.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: '?')
  rescue Encoding::UndefinedConversionError, Encoding::InvalidByteSequenceError
    text.to_s.dup.force_encoding(Encoding::UTF_8).scrub('?')
  end
end
