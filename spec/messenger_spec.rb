require_relative '../messenger'
require_relative '../file_worker'

RSpec.describe Messenger do
  let(:api) { double('api') }
  let(:message) { double('message', from: double('from', language_code: 'en')) }

  it 'falls back to document when file exceeds upload limit' do
    messenger = described_class.new
    path = '/tmp/oversized.mp3'

    allow(File).to receive(:size).with(path).and_return(FileWorker::MAX_UPLOAD_BYTES + 1)
    allow(messenger).to receive(:send_as_document).and_return(true)

    expect(api).not_to receive(:send_audio)
    messenger.send_audio(api, 42, path, message)
  end
end
