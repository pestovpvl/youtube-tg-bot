module TestHelpers
  def create_mock_message(text: 'test', chat_id: 12345, language_code: 'en')
    double('message',
      text: text,
      chat: double('chat', id: chat_id),
      from: double('from', language_code: language_code),
      is_a?: true
    )
  end
  
  def create_mock_bot(api: nil)
    api ||= double('api')
    double('bot', api: api)
  end
  
  def create_mock_ffmpeg_movie(size: 40000000, duration: 300)
    double('FFMPEG::Movie', size: size, duration: duration)
  end
  
  def mock_ytdlp_success(output: '', error: '')
    allow(Open3).to receive(:capture3).and_return([output, error, double('status', success?: true)])
  end
  
  def mock_ytdlp_failure(output: '', error: 'Download failed')
    allow(Open3).to receive(:capture3).and_return([output, error, double('status', success?: false)])
  end
  
  def setup_temp_file(path = '/tmp/test.mp3')
    allow(File).to receive(:exist?).with(path).and_return(true)
    allow(File).to receive(:size).with(path).and_return(40000000)
    allow(File).to receive(:basename).with(path, '.mp3').and_return('test')
    path
  end
end

RSpec.configure do |config|
  config.include TestHelpers
end
