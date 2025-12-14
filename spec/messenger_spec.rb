require 'tmpdir'
require_relative '../messenger'
require_relative '../file_worker'

RSpec.describe Messenger do
  let(:api) { double('api') }
  let(:message) { double('message', from: double('from', language_code: 'en')) }
  let(:response_error_class) { Class.new(StandardError) }

  before do
    stub_const('Telegram::Bot::Exceptions::ResponseError', response_error_class)
  end

  it 'falls back to document when file exceeds upload limit' do
    messenger = described_class.new
    path = '/tmp/oversized.mp3'

    allow(File).to receive(:size).with(path).and_return(FileWorker::MAX_UPLOAD_BYTES + 1)
    expect(messenger).to receive(:send_as_document).with(api, 42, path, 'oversized', message).and_return(true)

    messenger.send_audio(api, 42, path, message)
  end

  it 'logs size when Telegram response error occurs' do
    messenger = described_class.new
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'foo.mp3')
      File.write(path, 'data')

      allow(File).to receive(:size).with(path).and_return(123)
      expect(messenger).to receive(:warn).with(/Send failed:.*size=123/)
      allow(messenger).to receive(:send_audio_fallback).and_return(true)
      allow(api).to receive(:send_audio).and_raise(response_error_class.new('boom'))

      messenger.send_audio(api, 99, path, message)
    end
  end

  it 'logs size when generic error occurs' do
    messenger = described_class.new
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'foo.m4a')
      File.write(path, 'data')

      allow(File).to receive(:size).with(path).and_return(456)
      expect(messenger).to receive(:warn).with(/Send failed:.*size=456/)
      allow(messenger).to receive(:send_as_document).and_return(true)
      allow(api).to receive(:send_audio).and_raise(StandardError, 'boom')

      messenger.send_audio(api, 100, path, message)
    end
  end
end
