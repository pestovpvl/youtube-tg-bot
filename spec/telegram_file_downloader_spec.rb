require 'fileutils'
require_relative '../telegram_file_downloader'

RSpec.describe TelegramFileDownloader do
  let(:api) { double('api') }
  let(:bot) { double('bot', api: api) }
  let(:file) { double('file', file_path: 'videos/source.mp4') }
  let(:downloader) { described_class.new(bot, 'token') }

  after do
    FileUtils.rm_rf('downloads/telegram_media')
  end

  it 'downloads a Telegram file to a local path' do
    allow(api).to receive(:get_file).with(file_id: 'file-1').and_return(file)
    allow(SecureRandom).to receive(:hex).and_return('abc123')
    stub_request(:get, 'https://api.telegram.org/file/bottoken/videos/source.mp4')
      .to_return(status: 200, body: "VIDEO\xFF".b)

    path = downloader.download(file_id: 'file-1', title: 'My Video.mov')

    expect(path).to eq(File.join('downloads', 'telegram_media', 'abc123', 'My-Video.mp4'))
    expect(File.binread(path)).to eq("VIDEO\xFF".b)
  end

  it 'raises when Telegram file download fails' do
    allow(api).to receive(:get_file).with(file_id: 'file-1').and_return(file)
    stub_request(:get, 'https://api.telegram.org/file/bottoken/videos/source.mp4')
      .to_return(status: 404, body: 'missing')

    expect { downloader.download(file_id: 'file-1', title: 'video') }
      .to raise_error(/Telegram file download failed: 404/)
  end

  it 'does not mask errors raised before a download directory is created' do
    allow(api).to receive(:get_file).with(file_id: 'file-1').and_return(double('file', file_path: nil))

    expect { downloader.download(file_id: 'file-1', title: 'video') }
      .to raise_error(/Telegram file path is missing/)
  end

  it 'falls back when the title basename is reserved' do
    allow(api).to receive(:get_file).with(file_id: 'file-1').and_return(file)
    allow(SecureRandom).to receive(:hex).and_return('abc123')
    stub_request(:get, 'https://api.telegram.org/file/bottoken/videos/source.mp4')
      .to_return(status: 200, body: 'video')

    path = downloader.download(file_id: 'file-1', title: '.')

    expect(path).to eq(File.join('downloads', 'telegram_media', 'abc123', 'telegram-file.mp4'))
  end

  it 'uses numeric download timeout environment values' do
    original_timeout = ENV['TELEGRAM_FILE_DOWNLOAD_TIMEOUT']
    original_open_timeout = ENV['TELEGRAM_FILE_DOWNLOAD_OPEN_TIMEOUT']
    ENV['TELEGRAM_FILE_DOWNLOAD_TIMEOUT'] = '45'
    ENV['TELEGRAM_FILE_DOWNLOAD_OPEN_TIMEOUT'] = '7'

    connection = downloader.send(:connection)

    expect(connection.options.timeout).to eq(45)
    expect(connection.options.open_timeout).to eq(7)
  ensure
    ENV['TELEGRAM_FILE_DOWNLOAD_TIMEOUT'] = original_timeout
    ENV['TELEGRAM_FILE_DOWNLOAD_OPEN_TIMEOUT'] = original_open_timeout
  end
end
