require 'tmpdir'
require 'fileutils'
require_relative '../file_worker'

RSpec.describe FileWorker do
  let(:api) { double('api', send_message: true) }
  let(:bot) { double('bot', api: api) }
  let(:message) { double('message', from: double('from', language_code: 'en')) }
  let(:status_success) { instance_double(Process::Status, success?: true) }
  let(:status_failure) { instance_double(Process::Status, success?: false) }

  describe '#process' do
    it 'returns original file when size is below limit' do
      Dir.mktmpdir do |dir|
        file = File.join(dir, 'small.mp3')
        File.write(file, 'data')

        worker = FileWorker.new(file, bot, 123, message)
        result = worker.process

        expect(result).to eq([file])
        expect(File).to exist(file)
      end
    end

    it 'splits large files and recurses oversized parts' do
      Dir.mktmpdir do |dir|
        file = File.join(dir, 'audio.m4a')
        File.write(file, 'data')

        allow(File).to receive(:size).and_wrap_original do |m, path|
          case File.basename(path)
          when 'audio.m4a'
            40 * 1024 * 1024
          when 'audio_part_00.m4a'
            20 * 1024 * 1024
          when 'audio_part_01.m4a'
            10 * 1024 * 1024
          when 'audio_part_00_part_00.m4a'
            10 * 1024 * 1024
          when 'audio_part_00_part_01.m4a'
            9 * 1024 * 1024
          else
            m.call(path)
          end
        end

        allow(FFMPEG::Movie).to receive(:new) do |path|
          duration =
            case File.basename(path)
            when 'audio.m4a' then 100
            when 'audio_part_00.m4a' then 50
            when 'audio_part_01.m4a' then 30
            when 'audio_part_00_part_00.m4a' then 10
            when 'audio_part_00_part_01.m4a' then 10
            else 10
            end

          instance_double(FFMPEG::Movie, duration: duration)
        end

        allow(Open3).to receive(:capture3) do |_binary, *_args|
          output_pattern = _args.last
          part1 = output_pattern.sub('%02d', '00')
          part2 = output_pattern.sub('%02d', '01')
          FileUtils.mkdir_p(File.dirname(part1))
          File.write(part1, 'part1')
          File.write(part2, 'part2')

          ['', '', status_success]
        end

        expect(api).to receive(:send_message).with(hash_including(text: /split it into smaller parts/))

        worker = FileWorker.new(file, bot, 123, message)
        result = worker.process

        expect(result).to match_array(
          [
            File.join(dir, 'audio_part_01.m4a'),
            File.join(dir, 'audio_part_00_part_01.m4a'),
            File.join(dir, 'audio_part_00_part_00.m4a')
          ]
        )
        expect(File).not_to exist(file)
      end
    end

    it 'returns original file when segmentation fails' do
      Dir.mktmpdir do |dir|
        file = File.join(dir, 'audio.mp3')
        File.write(file, 'data')

        allow(File).to receive(:size).with(file).and_return(60 * 1024 * 1024)
        allow(FFMPEG::Movie).to receive(:new).with(file).and_return(instance_double(FFMPEG::Movie, duration: 50))
        allow(Open3).to receive(:capture3).and_return(['', '', status_failure])

        worker = FileWorker.new(file, bot, 123, message)
        expect(worker.process).to eq([file])
        expect(File).to exist(file)
      end
    end

    it 'returns original file when no parts created' do
      Dir.mktmpdir do |dir|
        file = File.join(dir, 'audio.mp3')
        File.write(file, 'data')

        allow(File).to receive(:size).with(file).and_return(60 * 1024 * 1024)
        allow(FFMPEG::Movie).to receive(:new).with(file).and_return(instance_double(FFMPEG::Movie, duration: 50))
        allow(Open3).to receive(:capture3).and_return(['', '', status_success])

        worker = FileWorker.new(file, bot, 123, message)
        expect(worker.process).to eq([file])
        expect(File).to exist(file)
      end
    end

    it 'warns and keeps part when duration too short to split' do
      Dir.mktmpdir do |dir|
        file = File.join(dir, 'audio.mp3')
        File.write(file, 'data')

        allow(File).to receive(:size).and_call_original
        allow(File).to receive(:size).with(file).and_return(60 * 1024 * 1024)
        allow(File).to receive(:size).with(/part_00\.mp3$/).and_return(60 * 1024 * 1024)

        allow(FFMPEG::Movie).to receive(:new) do |path|
          duration = path == file ? 60 : 0.5
          instance_double(FFMPEG::Movie, duration: duration)
        end

        allow(Open3).to receive(:capture3) do |_binary, *_args|
          output_pattern = _args.last
          part = output_pattern.sub('%02d', '00')
          FileUtils.mkdir_p(File.dirname(part))
          File.write(part, 'part')
          ['', '', status_success]
        end

        worker = FileWorker.new(file, bot, 123, message)
        expect(worker).to receive(:warn).with(/Cannot split .*duration too short/)
        result = worker.process

        expect(result).to eq([File.join(dir, 'audio_part_00.mp3')])
      end
    end

    it 'logs deletion failure but returns parts' do
      Dir.mktmpdir do |dir|
        file = File.join(dir, 'audio.mp3')
        File.write(file, 'data')

        allow(File).to receive(:size).and_call_original
        allow(File).to receive(:size).with(file).and_return(60 * 1024 * 1024)
        allow(File).to receive(:size).with(/part_00\.mp3$/).and_return(10 * 1024 * 1024)

        allow(FFMPEG::Movie).to receive(:new) do |path|
          duration = path == file ? 60 : 10
          instance_double(FFMPEG::Movie, duration: duration)
        end

        allow(Open3).to receive(:capture3) do |_binary, *_args|
          output_pattern = _args.last
          part = output_pattern.sub('%02d', '00')
          FileUtils.mkdir_p(File.dirname(part))
          File.write(part, 'part')
          ['', '', status_success]
        end

        allow(File).to receive(:delete).with(file).and_raise(StandardError, 'perm')

        worker = FileWorker.new(file, bot, 123, message)
        expect(worker).to receive(:warn).with(/Failed to delete original file .*perm/)
        result = worker.process

        expect(result).to eq([File.join(dir, 'audio_part_00.mp3')])
      end
    end

    it 'returns original file on unexpected error and logs' do
      Dir.mktmpdir do |dir|
        file = File.join(dir, 'audio.mp3')
        File.write(file, 'data')

        allow(File).to receive(:size).with(file).and_raise(StandardError, 'boom')

        worker = FileWorker.new(file, bot, 123, message)
        expect(worker).to receive(:warn).with(/Splitting failed: boom/)
        expect(worker.process).to eq([file])
      end
    end
  end

  describe '#send_chunking_notice' do
    it 'logs failure without raising' do
      allow(api).to receive(:send_message).and_raise(StandardError, 'network')
      worker = FileWorker.new('dummy', bot, 123, message)

      expect(worker).to receive(:warn).with('Cannot send chunking notice')
      expect { worker.send(:send_chunking_notice, 3) }.not_to raise_error
    end
  end

  describe '#segment_outputs' do
    it 'returns matching files when names include square brackets' do
      Dir.mktmpdir do |dir|
        pattern = File.join(dir, 'LUMEN [FULL HD]_part_%02d.mp3')
        first_part = pattern.sub('%02d', '00')
        second_part = pattern.sub('%02d', '01')
        File.write(first_part, 'part 1')
        File.write(second_part, 'part 2')

        worker = FileWorker.new('dummy', bot, 123, message)
        result = worker.send(:segment_outputs, pattern)

        expect(result).to eq([second_part, first_part])
      end
    end
  end
end
