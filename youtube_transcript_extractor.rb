require 'fileutils'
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
      warn "yt-dlp transcript extraction failed: #{err}"
      return nil
    end

    files = Dir.glob(File.join(dir, '*.vtt')).sort
    return nil if files.empty?

    transcript = files.map { |file| parse_vtt(File.read(file)) }.join("\n\n").strip
    transcript.empty? ? nil : transcript
  rescue Errno::ENOENT => e
    warn "yt-dlp transcript extraction unavailable: #{e.message}"
    nil
  ensure
    FileUtils.remove_entry(dir) if dir && File.exist?(dir)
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
    line.gsub(/<[^>]+>/, '')
        .gsub(/&amp;/, '&')
        .gsub(/&lt;/, '<')
        .gsub(/&gt;/, '>')
        .gsub(/\[[^\]]+\]/, '')
        .strip
  end
end
