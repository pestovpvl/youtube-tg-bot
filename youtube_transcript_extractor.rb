require 'fileutils'
require 'cgi'
require 'open3'
require 'securerandom'

class YouTubeTranscriptExtractor
  YTDLP = 'yt-dlp'
  DEFAULT_LANGS = 'ru,en.*'

  def extract(url)
    dir = File.join('downloads', 'transcripts', SecureRandom.hex(6))
    FileUtils.mkdir_p(dir)
    template = File.join(dir, '%(title).120s.%(ext)s')

    _out, err, status = Open3.capture3(
      YTDLP,
      '--skip-download',
      '--write-subs',
      '--write-auto-subs',
      '--sub-langs', ENV.fetch('YTDLP_TRANSCRIPT_LANGS', DEFAULT_LANGS),
      '--sub-format', 'vtt',
      '-o', template,
      '--no-playlist',
      url
    )

    unless status.success?
      err = normalize_error(err)
      warn "yt-dlp transcript extraction failed: #{err}"
      return nil
    end

    files = Dir.glob(File.join(dir, '*.vtt')).sort
    return nil if files.empty?

    transcript_file = select_best_vtt(files)
    transcript = parse_vtt(File.read(transcript_file)).strip
    transcript.empty? ? nil : transcript
  rescue Errno::ENOENT => e
    warn "yt-dlp transcript extraction unavailable: #{e.message}"
    nil
  rescue => e
    warn "yt-dlp transcript extraction failed unexpectedly: #{e.class}: #{e.message}"
    nil
  ensure
    cleanup_dir(dir)
  end

  def parse_vtt(content)
    lines = content.to_s
                   .each_line
                   .map(&:strip)
                   .reject { |line| skip_line?(line) }
                   .map { |line| clean_caption_line(line) }
                   .reject(&:empty?)

    lines.each_with_object([]) do |line, deduped|
      deduped << line unless deduped.last == line
    end.join(' ')
         .gsub(/\s+/, ' ')
         .strip
  end

  private

  def skip_line?(line)
    line.empty? ||
      line == 'WEBVTT' ||
      line.start_with?('Kind:', 'Language:', 'NOTE') ||
      line.match?(/\A\d+\z/) ||
      line.include?('-->')
  end

  def clean_caption_line(line)
    cleaned = line.gsub(/<[^>]+>/, '')
                  .gsub(/\[[^\]]+\]/, '')
                  .strip
    CGI.unescapeHTML(cleaned)
  end

  def select_best_vtt(files)
    language_preferences.each do |lang|
      match = files.find do |file|
        basename = File.basename(file).downcase
        basename.match?(/(?:\.|-)#{Regexp.escape(lang)}(?:[.\-_]|$)/)
      end
      return match if match
    end

    files.first
  end

  def language_preferences
    ENV.fetch('YTDLP_TRANSCRIPT_LANGS', DEFAULT_LANGS)
       .split(',')
       .map { |lang| lang.strip.downcase.gsub(/\.\*\z/, '').gsub(/\W+\z/, '') }
       .reject(&:empty?)
  end

  def cleanup_dir(dir)
    return unless dir && File.exist?(dir)

    FileUtils.remove_entry(dir)
  rescue => e
    warn "Failed to remove transcript directory #{dir}: #{e.class}: #{e.message}"
  end

  def normalize_error(err)
    value = err.to_s
    return value if value.encoding == Encoding::UTF_8 && value.valid_encoding?

    candidate = value.dup
    if candidate.encoding == Encoding::ASCII_8BIT || candidate.encoding == Encoding::BINARY
      candidate.force_encoding(Encoding::UTF_8)
      return candidate if candidate.valid_encoding?

      return candidate.scrub('?')
    end

    candidate.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: '?')
  rescue Encoding::UndefinedConversionError, Encoding::InvalidByteSequenceError
    candidate.force_encoding(Encoding::UTF_8).scrub('?')
  end
end
