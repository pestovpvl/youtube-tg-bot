require 'fileutils'
require 'uri'

class YouTubeContentService
  class AlreadyProcessing < StandardError; end
  class StorageUnavailable < StandardError; end
  class UnsupportedSource < StandardError; end

  YOUTUBE_HOSTS = %w[youtube.com www.youtube.com m.youtube.com youtu.be].freeze

  def initialize(content_repo:, transcript_extractor:, audio_transcription_service:, downloader_factory:)
    @content_repo = content_repo
    @transcript_extractor = transcript_extractor
    @audio_transcription_service = audio_transcription_service
    @downloader_factory = downloader_factory
  end

  def prepare_transcript(material, progress: nil)
    existing = material['transcript'].to_s.strip
    return existing unless existing.empty?

    material_id = material.fetch('id')
    url = material['source_url'].to_s
    raise UnsupportedSource, 'Material is not a YouTube link' unless youtube_url?(url)

    case @content_repo.claim_transcription(material_id)
    when :claimed
      nil
    when :processing
      raise AlreadyProcessing, 'Material transcription is already in progress'
    when :completed
      stored = @content_repo.find_material(material_id)
      transcript = stored && stored['transcript'].to_s.strip
      return transcript unless transcript.to_s.empty?
      raise StorageUnavailable, 'Completed transcript could not be loaded'
    else
      raise StorageUnavailable, 'Material transcription state could not be reserved'
    end

    begin
      downloader = @downloader_factory.call
      source_urls = playlist_url?(url) ? downloader.urls_from(url) : [url]
      raise UnsupportedSource, 'YouTube playlist contains no supported videos' if source_urls.empty?

      transcripts = source_urls.each_with_index.map do |source_url, index|
        progress&.call(:processing_video, { index: index + 1, total: source_urls.size })
        prompt = source_urls.size > 1 ? source_url : material['title']
        text = transcript_for(source_url, prompt, downloader, progress).to_s.strip
        next '' if text.empty?

        source_urls.size > 1 ? "Video #{index + 1}: #{source_url}\n#{text}" : text
      end
      transcript = transcripts.reject(&:empty?).join("\n\n").strip

      raise 'Transcription produced no text' if transcript.empty?

      unless @content_repo.complete_transcription(material_id, transcript)
        raise StorageUnavailable, 'Completed transcript could not be saved'
      end
      transcript
    rescue => e
      @content_repo.fail_transcription(material_id, safe_text(e.message))
      raise
    end
  end

  private

  def transcript_for(url, prompt_value, downloader, progress)
    progress&.call(:checking_subtitles, {})
    transcript = @transcript_extractor.extract(url).to_s.strip
    return transcript unless transcript.empty?

    raise 'OPENAI_API_KEY is not configured' unless @audio_transcription_service.configured?

    progress&.call(:preparing_audio, {})
    files = downloader.download_audio_for_transcription(url)
    begin
      prompt = prompt_value.to_s.strip
      prompt = url if prompt.empty?
      files.each_with_index.map do |path, index|
        progress&.call(:transcribing_file, { index: index + 1, total: files.size })
        @audio_transcription_service.transcribe_file(
          path,
          prompt: prompt,
          progress: ->(part, total) { progress&.call(:transcribing_part, { index: part, total: total }) }
        )
      end.reject(&:empty?).join("\n\n").strip
    ensure
      cleanup_audio_files(files)
    end
  end

  def youtube_url?(url)
    uri = URI.parse(url)
    uri.is_a?(URI::HTTP) && YOUTUBE_HOSTS.include?(uri.host.to_s.downcase)
  rescue URI::InvalidURIError
    false
  end

  def playlist_url?(url)
    uri = URI.parse(url)
    uri.path.to_s.include?('/playlist') || URI.decode_www_form(uri.query.to_s).any? { |key, _| key == 'list' }
  rescue URI::InvalidURIError, ArgumentError
    false
  end

  def cleanup_audio_files(files)
    Array(files).map { |path| File.dirname(path) }.uniq.each do |dir|
      next unless File.exist?(dir)

      FileUtils.remove_entry(dir)
    rescue => e
      warn "Failed to remove transcription audio directory #{safe_text(dir)}: #{e.class}: #{safe_text(e.message)}"
    end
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
