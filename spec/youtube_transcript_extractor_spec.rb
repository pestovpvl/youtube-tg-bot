require_relative '../youtube_transcript_extractor'

RSpec.describe YouTubeTranscriptExtractor do
  describe '#parse_vtt' do
    it 'removes timestamps, tags, metadata, and repeated caption lines' do
      content = <<~VTT
        WEBVTT
        Kind: captions
        Language: en

        00:00:00.000 --> 00:00:02.000
        <c>Hello &amp; welcome</c>

        00:00:02.000 --> 00:00:04.000
        <c>Hello &amp; welcome</c>

        00:00:04.000 --> 00:00:06.000
        [Music]
        This matters.
      VTT

      expect(described_class.new.parse_vtt(content)).to eq('Hello & welcome This matters.')
    end
  end
end
