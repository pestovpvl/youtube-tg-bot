require 'tmpdir'
require 'fileutils'
require_relative '../audio_transcription_service'

RSpec.describe AudioTranscriptionService do
  let(:service) { described_class.new(api_key: 'test-key', model: 'gpt-4o-transcribe') }

  describe '#configured?' do
    it 'returns false without an API key' do
      expect(described_class.new(api_key: '').configured?).to be(false)
    end
  end

  describe '#parse_transcription_response' do
    it 'parses json text responses' do
      result = service.send(:parse_transcription_response, '{"text":"hello"}')

      expect(result).to eq('hello')
    end

    it 'keeps plain text responses' do
      result = service.send(:parse_transcription_response, 'hello')

      expect(result).to eq('hello')
    end
  end

  describe '#multipart_body' do
    let(:tmp_dir) { Dir.mktmpdir }
    let(:audio_path) { File.join(tmp_dir, 'part.mp3') }

    after do
      FileUtils.remove_entry(tmp_dir) if File.exist?(tmp_dir)
    end

    it 'includes model, prompt, and file bytes' do
      File.binwrite(audio_path, "MP3DATA\xFF".b)

      body = service.send(
        :multipart_body,
        'boundary',
        fields: { 'model' => 'gpt-4o-transcribe', 'prompt' => 'context' },
        file_path: audio_path
      )

      expect(body.encoding).to eq(Encoding::BINARY)
      expect(body).to include('name="model"')
      expect(body).to include('gpt-4o-transcribe')
      expect(body).to include('name="prompt"')
      expect(body).to include('context')
      expect(body).to include('filename="part.mp3"')
      expect(body).to include("MP3DATA\xFF".b)
    end
  end

  describe '#run_ffmpeg' do
    it 'returns false when ffmpeg is unavailable' do
      allow(Open3).to receive(:capture3).and_raise(Errno::ENOENT, 'ffmpeg')

      result = service.send(:run_ffmpeg, ['ffmpeg', '-version'], 'test')

      expect(result).to be(false)
    end
  end

  describe '#cleanup_dir' do
    it 'does not raise when cleanup fails' do
      allow(File).to receive(:exist?).with('/tmp/transcription').and_return(true)
      allow(FileUtils).to receive(:remove_entry).with('/tmp/transcription').and_raise(StandardError, 'busy')

      expect { service.send(:cleanup_dir, '/tmp/transcription') }.not_to raise_error
    end
  end

  describe '#safe_text' do
    it 'preserves valid UTF-8 bytes tagged as ASCII-8BIT' do
      value = "résumé €".dup.force_encoding(Encoding::ASCII_8BIT)

      result = service.send(:safe_text, value)

      expect(result).to eq('résumé €')
      expect(result.encoding).to eq(Encoding::UTF_8)
    end
  end

  describe '#transcribe_file' do
    it 'reports each prepared part before transcription' do
      path = File.join(Dir.tmpdir, 'source.mp3')
      parts = %w[part-1.mp3 part-2.mp3]
      allow(File).to receive(:exist?).with(path).and_return(true)
      allow(service).to receive(:prepare_audio).and_return(path)
      allow(service).to receive(:split_if_needed).and_return(parts)
      allow(service).to receive(:transcribe_part).and_return('one', 'two')
      allow(service).to receive(:cleanup_dir)
      progress = []

      result = service.transcribe_file(path, progress: ->(index, total) { progress << [index, total] })

      expect(result).to eq("one\n\ntwo")
      expect(progress).to eq([[1, 2], [2, 2]])
    end
  end

  describe '#split_if_needed' do
    it 'returns the original file when size and duration are within transcription limits' do
      tmp_dir = Dir.mktmpdir
      source = File.join(tmp_dir, 'source.mp3')
      File.binwrite(source, 'small mp3')

      allow(service).to receive(:audio_duration).with(source).and_return(300.0)
      expect(service).not_to receive(:run_ffmpeg)

      result = service.send(:split_if_needed, source, tmp_dir)

      expect(result).to eq([source])
    ensure
      FileUtils.remove_entry(tmp_dir) if tmp_dir && File.exist?(tmp_dir)
    end

    it 'segments audio when duration exceeds the transcription duration limit even if file size is allowed' do
      tmp_dir = Dir.mktmpdir
      source = File.join(tmp_dir, 'source.mp3')
      part_one = File.join(tmp_dir, 'part_000.mp3')
      part_two = File.join(tmp_dir, 'part_001.mp3')
      File.binwrite(source, 'small mp3')
      File.binwrite(part_one, 'part one')
      File.binwrite(part_two, 'part two')

      allow(service).to receive(:audio_duration).with(source).and_return(1_450.43)
      allow(service).to receive(:audio_duration).with(part_one).and_return(725.0)
      allow(service).to receive(:audio_duration).with(part_two).and_return(725.0)
      allow(service).to receive(:run_ffmpeg).and_return(true)

      result = service.send(:split_if_needed, source, tmp_dir)

      expect(result).to eq([part_one, part_two])
      expect(service).to have_received(:run_ffmpeg) do |args, label|
        expect(label).to eq('audio segmentation')
        expect(args).to include('-segment_time', '600')
      end
    ensure
      FileUtils.remove_entry(tmp_dir) if tmp_dir && File.exist?(tmp_dir)
    end

    it 'segments audio when duration cannot be determined for a file under the byte limit' do
      tmp_dir = Dir.mktmpdir
      source = File.join(tmp_dir, 'source.mp3')
      part = File.join(tmp_dir, 'part_000.mp3')
      File.binwrite(source, 'small mp3')
      File.binwrite(part, 'part one')

      allow(service).to receive(:audio_duration).with(source).and_return(nil)
      allow(service).to receive(:audio_duration).with(part).and_return(600.0)
      allow(service).to receive(:run_ffmpeg).and_return(true)

      result = service.send(:split_if_needed, source, tmp_dir)

      expect(result).to eq([part])
      expect(service).to have_received(:run_ffmpeg)
    ensure
      FileUtils.remove_entry(tmp_dir) if tmp_dir && File.exist?(tmp_dir)
    end

    it 'does not inspect duration before segmenting an oversized file' do
      tmp_dir = Dir.mktmpdir
      original_max_upload_bytes = ENV['TRANSCRIPTION_MAX_UPLOAD_BYTES']
      source = File.join(tmp_dir, 'source.mp3')
      part = File.join(tmp_dir, 'part_000.mp3')
      File.binwrite(source, 'x' * 1_100_000)
      File.binwrite(part, 'part one')
      ENV['TRANSCRIPTION_MAX_UPLOAD_BYTES'] = '1000000'
      oversized_service = described_class.new(api_key: 'test-key', model: 'gpt-4o-transcribe')

      allow(oversized_service).to receive(:audio_duration).with(source).and_raise('duration should not be checked')
      allow(oversized_service).to receive(:audio_duration).with(part).and_return(600.0)
      allow(oversized_service).to receive(:run_ffmpeg).and_return(true)

      result = oversized_service.send(:split_if_needed, source, tmp_dir)

      expect(result).to eq([part])
    ensure
      ENV['TRANSCRIPTION_MAX_UPLOAD_BYTES'] = original_max_upload_bytes
      FileUtils.remove_entry(tmp_dir) if tmp_dir && File.exist?(tmp_dir)
    end

    it 'raises when a segmented part still exceeds the transcription duration limit' do
      tmp_dir = Dir.mktmpdir
      source = File.join(tmp_dir, 'source.mp3')
      part = File.join(tmp_dir, 'part_000.mp3')
      File.binwrite(source, 'small mp3')
      File.binwrite(part, 'part one')

      allow(service).to receive(:audio_duration).with(source).and_return(1_450.43)
      allow(service).to receive(:audio_duration).with(part).and_return(1_450.43)
      allow(service).to receive(:run_ffmpeg).and_return(true)

      expect { service.send(:split_if_needed, source, tmp_dir) }
        .to raise_error(RuntimeError, /overlong parts: part_000\.mp3/)
    ensure
      FileUtils.remove_entry(tmp_dir) if tmp_dir && File.exist?(tmp_dir)
    end

    it 'raises when a segmented part duration cannot be determined' do
      tmp_dir = Dir.mktmpdir
      source = File.join(tmp_dir, 'source.mp3')
      part = File.join(tmp_dir, 'part_000.mp3')
      File.binwrite(source, 'small mp3')
      File.binwrite(part, 'part one')

      allow(service).to receive(:audio_duration).with(source).and_return(1_450.43)
      allow(service).to receive(:audio_duration).with(part).and_return(nil)
      allow(service).to receive(:run_ffmpeg).and_return(true)

      expect { service.send(:split_if_needed, source, tmp_dir) }
        .to raise_error(RuntimeError, /Could not determine segmented audio duration for parts: part_000\.mp3/)
    ensure
      FileUtils.remove_entry(tmp_dir) if tmp_dir && File.exist?(tmp_dir)
    end

    it 'mentions both byte and duration limits when segmentation fails' do
      tmp_dir = Dir.mktmpdir
      source = File.join(tmp_dir, 'source.mp3')
      File.binwrite(source, 'small mp3')

      allow(service).to receive(:audio_duration).with(source).and_return(1_450.43)
      allow(service).to receive(:run_ffmpeg).and_return(false)

      expect { service.send(:split_if_needed, source, tmp_dir) }
        .to raise_error(RuntimeError, /bytes and 1320 seconds/)
    ensure
      FileUtils.remove_entry(tmp_dir) if tmp_dir && File.exist?(tmp_dir)
    end
  end
end
