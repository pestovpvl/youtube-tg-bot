require 'tmpdir'
require 'fileutils'
require_relative '../content_repository'
require_relative '../youtube_content_service'

RSpec.describe YouTubeContentService do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:repo) { ContentRepository.new(db_path: File.join(tmp_dir, 'content.sqlite3')) }
  let(:extractor) { instance_double('YouTubeTranscriptExtractor') }
  let(:transcriber) { instance_double('AudioTranscriptionService', configured?: true) }
  let(:downloader) { instance_double('YouTubeDownloader') }
  let(:service) do
    described_class.new(
      content_repo: repo,
      transcript_extractor: extractor,
      audio_transcription_service: transcriber,
      downloader_factory: -> { downloader }
    )
  end

  after do
    FileUtils.remove_entry(tmp_dir) if File.exist?(tmp_dir)
  end

  def create_material(transcript: nil)
    id = repo.create_material(
      telegram_user_id: 1,
      chat_id: 2,
      message_id: 3,
      source_type: 'link',
      source_url: 'https://www.youtube.com/watch?v=abc123',
      title: 'Video',
      transcript: transcript,
      language: 'en'
    )
    repo.find_material(id)
  end

  it 'accepts supported vk links' do
    material = create_material
    material['source_url'] = 'https://vk.com/video-1_2'
    allow(extractor).to receive(:extract).with(material['source_url']).and_return('VK transcript')

    expect(service.prepare_transcript(material)).to eq('VK transcript')
  end

  it 'accepts supported rutube links' do
    material = create_material
    material['source_url'] = 'https://rutube.ru/video/abc123/'
    allow(extractor).to receive(:extract).with(material['source_url']).and_return('RuTube transcript')

    expect(service.prepare_transcript(material)).to eq('RuTube transcript')
  end

  it 'rejects unsupported links' do
    material = create_material
    material['source_url'] = 'https://example.com/video/abc123'

    expect { service.prepare_transcript(material) }
      .to raise_error(described_class::UnsupportedSource, 'Material is not a supported video link')
  end

  it 'reuses a stored transcript without external work' do
    material = create_material(transcript: 'Stored transcript')
    allow(extractor).to receive(:extract)

    expect(service.prepare_transcript(material)).to eq('Stored transcript')
    expect(extractor).not_to have_received(:extract)
  end

  it 'stores YouTube subtitles when available' do
    material = create_material
    allow(extractor).to receive(:extract).with(material['source_url']).and_return('Subtitle transcript')

    result = service.prepare_transcript(material)

    expect(result).to eq('Subtitle transcript')
    stored = repo.find_material(material['id'])
    expect(stored['transcript']).to eq('Subtitle transcript')
    expect(stored['transcription_status']).to eq('completed')
  end

  it 'downloads and transcribes audio when subtitles are unavailable' do
    material = create_material
    audio_dir = File.join(tmp_dir, 'audio')
    audio_path = File.join(audio_dir, 'video.mp3')
    FileUtils.mkdir_p(audio_dir)
    File.binwrite(audio_path, 'audio')

    allow(extractor).to receive(:extract).and_return(nil)
    allow(downloader).to receive(:download_audio_for_transcription).and_return([audio_path])
    allow(transcriber).to receive(:transcribe_file).with(
      audio_path,
      prompt: 'Video',
      progress: kind_of(Proc)
    ).and_return('Audio transcript')

    expect(service.prepare_transcript(material)).to eq('Audio transcript')
    expect(File.exist?(audio_dir)).to be(false)
    expect(repo.find_material(material['id'])['transcript']).to eq('Audio transcript')
  end

  it 'uses the video URL as the transcription prompt when the title is blank' do
    material = create_material
    material['title'] = '  '
    audio_dir = File.join(tmp_dir, 'blank-title-audio')
    audio_path = File.join(audio_dir, 'video.mp3')
    FileUtils.mkdir_p(audio_dir)
    File.binwrite(audio_path, 'audio')

    allow(extractor).to receive(:extract).and_return(nil)
    allow(downloader).to receive(:download_audio_for_transcription).and_return([audio_path])
    expect(transcriber).to receive(:transcribe_file).with(
      audio_path,
      prompt: material['source_url'],
      progress: kind_of(Proc)
    ).and_return('Audio transcript')

    expect(service.prepare_transcript(material)).to eq('Audio transcript')
  end

  it 'rejects a second transcription claim while processing' do
    material = create_material
    expect(repo.claim_transcription(material['id'])).to eq(:claimed)

    expect { service.prepare_transcript(material) }
      .to raise_error(described_class::AlreadyProcessing)
  end

  it 'marks failed transcription so it can be retried' do
    material = create_material
    allow(extractor).to receive(:extract).and_raise('subtitle failure')

    expect { service.prepare_transcript(material) }.to raise_error('subtitle failure')
    expect(repo.find_material(material['id'])['transcription_status']).to eq('failed')
    expect(repo.claim_transcription(material['id'])).to eq(:claimed)
  end

  it 'reports storage failures separately from active processing' do
    material = create_material
    allow(repo).to receive(:claim_transcription).with(material['id']).and_return(:unavailable)

    expect { service.prepare_transcript(material) }
      .to raise_error(described_class::StorageUnavailable)
  end

  it 'loads a transcript completed by another worker while claiming' do
    material = create_material
    repo.complete_transcription(material['id'], 'Concurrent transcript')
    allow(repo).to receive(:claim_transcription).with(material['id']).and_return(:completed)

    expect(service.prepare_transcript(material)).to eq('Concurrent transcript')
  end

  it 'raises a storage error when the completed transcript cannot be persisted' do
    material = create_material
    allow(extractor).to receive(:extract).and_return('Transcript')
    allow(repo).to receive(:complete_transcription).with(material['id'], 'Transcript').and_return(false)

    expect { service.prepare_transcript(material) }
      .to raise_error(described_class::StorageUnavailable, 'Completed transcript could not be saved')
    expect(repo.find_material(material['id'])['transcription_status']).to eq('failed')
  end

  it 'combines transcripts for every video in a YouTube playlist' do
    material = create_material
    material['source_url'] = 'https://www.youtube.com/playlist?list=PL123'
    urls = [
      'https://www.youtube.com/watch?v=one',
      'https://www.youtube.com/watch?v=two'
    ]
    allow(downloader).to receive(:urls_from).with(material['source_url']).and_return(urls)
    allow(extractor).to receive(:extract).with(urls[0]).and_return('First transcript')
    allow(extractor).to receive(:extract).with(urls[1]).and_return('Second transcript')

    result = service.prepare_transcript(material)

    expect(result).to include("Video 1: #{urls[0]}\nFirst transcript")
    expect(result).to include("Video 2: #{urls[1]}\nSecond transcript")
    expect(repo.find_material(material['id'])['transcript']).to eq(result)
  end

  it 'uses each video URL as the transcription prompt for playlists' do
    material = create_material
    material['source_url'] = 'https://www.youtube.com/playlist?list=PL123'
    urls = [
      'https://www.youtube.com/watch?v=one',
      'https://www.youtube.com/watch?v=two'
    ]
    audio_paths = urls.each_index.map do |index|
      dir = File.join(tmp_dir, "playlist-audio-#{index}")
      FileUtils.mkdir_p(dir)
      path = File.join(dir, 'video.mp3')
      File.binwrite(path, 'audio')
      path
    end

    allow(downloader).to receive(:urls_from).with(material['source_url']).and_return(urls)
    allow(extractor).to receive(:extract).and_return(nil)
    allow(downloader).to receive(:download_audio_for_transcription).with(urls[0]).and_return([audio_paths[0]])
    allow(downloader).to receive(:download_audio_for_transcription).with(urls[1]).and_return([audio_paths[1]])
    expect(transcriber).to receive(:transcribe_file).with(audio_paths[0], prompt: urls[0], progress: kind_of(Proc)).and_return('First')
    expect(transcriber).to receive(:transcribe_file).with(audio_paths[1], prompt: urls[1], progress: kind_of(Proc)).and_return('Second')

    result = service.prepare_transcript(material)

    expect(result).to include('First', 'Second')
  end

  it 'omits playlist headers for videos with empty transcripts' do
    material = create_material
    material['source_url'] = 'https://www.youtube.com/playlist?list=PL123'
    urls = [
      'https://www.youtube.com/watch?v=empty',
      'https://www.youtube.com/watch?v=content'
    ]
    allow(downloader).to receive(:urls_from).with(material['source_url']).and_return(urls)
    allow(extractor).to receive(:extract).with(urls[0]).and_return(' ')
    allow(extractor).to receive(:extract).with(urls[1]).and_return('Useful transcript')
    allow(downloader).to receive(:download_audio_for_transcription).with(urls[0]).and_return([])

    result = service.prepare_transcript(material)

    expect(result).not_to include(urls[0])
    expect(result).to include("Video 2: #{urls[1]}\nUseful transcript")
  end

  it 'rejects a playlist when every video transcript is empty' do
    material = create_material
    material['source_url'] = 'https://www.youtube.com/playlist?list=PL123'
    urls = [
      'https://www.youtube.com/watch?v=empty-one',
      'https://www.youtube.com/watch?v=empty-two'
    ]
    allow(downloader).to receive(:urls_from).with(material['source_url']).and_return(urls)
    allow(extractor).to receive(:extract).and_return(nil)
    allow(downloader).to receive(:download_audio_for_transcription).and_return([])

    expect { service.prepare_transcript(material) }
      .to raise_error('Transcription produced no text')
    expect(repo.find_material(material['id'])['transcription_status']).to eq('failed')
  end

  it 'passes progress details as a positional hash on Ruby 3' do
    material = create_material
    audio_dir = File.join(tmp_dir, 'progress-audio')
    audio_path = File.join(audio_dir, 'video.mp3')
    FileUtils.mkdir_p(audio_dir)
    File.binwrite(audio_path, 'audio')
    events = []
    progress = ->(stage, details) { events << [stage, details] }

    allow(extractor).to receive(:extract).and_return(nil)
    allow(downloader).to receive(:download_audio_for_transcription).and_return([audio_path])
    allow(transcriber).to receive(:transcribe_file) do |progress: nil, **|
      progress.call(1, 2)
      'Transcript'
    end

    expect { service.prepare_transcript(material, progress: progress) }.not_to raise_error
    expect(events).to include(
      [:processing_video, { index: 1, total: 1 }],
      [:transcribing_file, { index: 1, total: 1 }],
      [:transcribing_part, { index: 1, total: 2 }]
    )
  end

  it 'normalizes safe text for binary values' do
    value = "résumé €".dup.force_encoding(Encoding::ASCII_8BIT)

    result = service.send(:safe_text, value)

    expect(result).to eq('résumé €')
    expect(result.encoding).to eq(Encoding::UTF_8)
  end
end
