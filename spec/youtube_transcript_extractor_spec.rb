require_relative '../youtube_transcript_extractor'

RSpec.describe YouTubeTranscriptExtractor do
  describe '#extract' do
    it 'returns nil when yt-dlp is unavailable' do
      allow(Open3).to receive(:capture3).and_raise(Errno::ENOENT, 'yt-dlp')

      expect(described_class.new.extract('https://youtu.be/example')).to be_nil
    end

    it 'returns nil for unexpected extraction failures' do
      allow(Open3).to receive(:capture3).and_raise(StandardError, 'boom')

      expect(described_class.new.extract('https://youtu.be/example')).to be_nil
    end
  end

  describe '#parse_vtt' do
    it 'removes timestamps, tags, metadata, and repeated caption lines' do
      content = <<~VTT
        WEBVTT
        Kind: captions
        Language: en

        00:00:00.000 --> 00:00:02.000
        <c>Hello &amp; welcome &quot;friend&#39;s&quot;</c>

        00:00:02.000 --> 00:00:04.000
        <c>Hello &amp; welcome &quot;friend&#39;s&quot;</c>

        00:00:04.000 --> 00:00:06.000
        [Music]
        This matters.
      VTT

      expect(described_class.new.parse_vtt(content)).to eq('Hello & welcome "friend\'s" This matters.')
    end
  end

  describe '#select_best_vtt' do
    it 'prefers the first configured language instead of concatenating all tracks' do
      original = ENV['YTDLP_TRANSCRIPT_LANGS']
      ENV['YTDLP_TRANSCRIPT_LANGS'] = 'ru,en.*'
      files = [
        '/tmp/video.en.vtt',
        '/tmp/video.ru.vtt'
      ]

      expect(described_class.new.send(:select_best_vtt, files)).to eq('/tmp/video.ru.vtt')
    ensure
      ENV['YTDLP_TRANSCRIPT_LANGS'] = original
    end
  end

  describe '#cleanup_dir' do
    it 'does not raise when cleanup fails' do
      allow(File).to receive(:exist?).with('/tmp/transcript').and_return(true)
      allow(FileUtils).to receive(:remove_entry).with('/tmp/transcript').and_raise(StandardError, 'busy')

      expect { described_class.new.send(:cleanup_dir, '/tmp/transcript') }.not_to raise_error
    end
  end
end
