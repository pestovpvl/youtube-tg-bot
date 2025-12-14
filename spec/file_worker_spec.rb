require 'tmpdir'
require 'fileutils'
require_relative '../file_worker'

RSpec.describe FileWorker do
  let(:api) { double('api', send_message: true) }
  let(:bot) { double('bot', api: api) }
  let(:message) { double('message', from: double('from', language_code: 'en')) }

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

        original_size = File.method(:size)
        allow(File).to receive(:size) do |path|
          case path
          when file
            40 * 1024 * 1024
          when /part_00\.m4a$/
            25 * 1024 * 1024
          when /part_01\.m4a$/
            10 * 1024 * 1024
          when /part_00_part_00\.m4a$/
            12 * 1024 * 1024
          when /part_00_part_01\.m4a$/
            12 * 1024 * 1024
          else
            original_size.call(path)
          end
        end

        allow(FFMPEG::Movie).to receive(:new) do |path|
          duration =
            case path
            when file
              100
            when /part_00\.m4a$/
              50
            when /part_01\.m4a$/
              30
            else
              10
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

          ['', '', instance_double(Process::Status, success?: true)]
        end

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
  end
end
