require 'fileutils'
require_relative '../ai_thinking_service'

RSpec.describe AIThinkingService do
  let(:service) do
    described_class.new(
      api_key: 'test-key',
      text_model: 'test-text-model',
      tts_model: 'test-tts-model',
      tts_voice: 'test-voice'
    )
  end
  let(:material) do
    {
      'id' => 1,
      'telegram_user_id' => 123,
      'source_type' => 'text',
      'title' => 'Material',
      'cleaned_text' => 'Important material text'
    }
  end

  def last_request_body
    JSON.parse(WebMock::RequestRegistry.instance.requested_signatures.hash.keys.last.body)
  end

  describe '#configured?' do
    it 'returns false without an API key' do
      expect(described_class.new(api_key: '').configured?).to be(false)
    end
  end

  describe '#connection' do
    it 'uses default timeouts when timeout env vars are invalid' do
      original_timeout = ENV['OPENAI_TIMEOUT']
      original_open_timeout = ENV['OPENAI_OPEN_TIMEOUT']
      ENV['OPENAI_TIMEOUT'] = ''
      ENV['OPENAI_OPEN_TIMEOUT'] = 'abc'

      connection = service.send(:connection)

      expect(connection.options.timeout).to eq(120)
      expect(connection.options.open_timeout).to eq(20)
    ensure
      ENV['OPENAI_TIMEOUT'] = original_timeout
      ENV['OPENAI_OPEN_TIMEOUT'] = original_open_timeout
    end

    it 'clamps configured timeouts to at least one second' do
      original_timeout = ENV['OPENAI_TIMEOUT']
      original_open_timeout = ENV['OPENAI_OPEN_TIMEOUT']
      ENV['OPENAI_TIMEOUT'] = '0'
      ENV['OPENAI_OPEN_TIMEOUT'] = '0'

      connection = service.send(:connection)

      expect(connection.options.timeout).to eq(1)
      expect(connection.options.open_timeout).to eq(1)
    ensure
      ENV['OPENAI_TIMEOUT'] = original_timeout
      ENV['OPENAI_OPEN_TIMEOUT'] = original_open_timeout
    end
  end

  describe '#summarize' do
    it 'sends material context and returns the model response' do
      stub = stub_request(:post, 'https://api.openai.com/v1/chat/completions')
             .to_return(
               status: 200,
               headers: { 'Content-Type' => 'application/json' },
               body: {
                 choices: [
                   { message: { content: 'Summary text' } }
                 ]
               }.to_json
             )

      result = service.summarize(material, lang: 'en')

      expect(result).to eq('Summary text')
      expect(stub).to have_been_requested
      request_body = last_request_body
      expect(request_body['model']).to eq('test-text-model')
      expect(request_body['temperature']).to eq(0.2)
      expect(request_body['user']).to be_a(String)
      expect(request_body['messages'].last['content']).to include('Important material text')
      expect(request_body['messages'].last['content']).to include('Main idea')
    end

    it 'uses the default context limit when AI_MAX_CONTEXT_CHARS is invalid' do
      original = ENV['AI_MAX_CONTEXT_CHARS']
      ENV['AI_MAX_CONTEXT_CHARS'] = 'abc'
      material_with_long_text = material.merge('cleaned_text' => 'x' * 2_000)

      stub_request(:post, 'https://api.openai.com/v1/chat/completions')
        .to_return(
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: { choices: [{ message: { content: 'Summary text' } }] }.to_json
        )

      service.summarize(material_with_long_text, lang: 'en')

      request_body = last_request_body
      expect(request_body['messages'].last['content']).to include('x' * 1_000)
    ensure
      ENV['AI_MAX_CONTEXT_CHARS'] = original
    end

    it 'raises a concise error when OpenAI returns an error' do
      stub_request(:post, 'https://api.openai.com/v1/chat/completions')
        .to_return(status: 500, body: 'server error')

      expect { service.summarize(material, lang: 'en') }
        .to raise_error(/OpenAI request failed: 500 server error/)
    end
  end

  describe '#answer_question' do
    it 'includes the question and material-only refusal instruction' do
      stub_request(:post, 'https://api.openai.com/v1/chat/completions')
        .to_return(
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: { choices: [{ message: { content: 'Answer' } }] }.to_json
        )

      service.answer_question(material, 'Why does this matter?', lang: 'en')

      request_body = last_request_body
      content = request_body['messages'].last['content']
      expect(content).to include('Why does this matter?')
      expect(content).to include('This mode only answers questions about the current material')
    end
  end

  describe '#speech_to_file' do
    before do
      allow(SecureRandom).to receive(:hex).and_return('abcd')
    end

    after do
      FileUtils.rm_f(File.join('downloads', 'tts', 'audio-abcd.mp3'))
    end

    it 'requests mp3 speech and writes the returned bytes' do
      stub_request(:post, 'https://api.openai.com/v1/audio/speech')
        .to_return(status: 200, body: 'MP3BYTES')

      path = service.speech_to_file('hello', lang: 'en', title: nil)

      expect(File.binread(path)).to eq('MP3BYTES')
      request_body = last_request_body
      expect(request_body).to include(
        'model' => 'test-tts-model',
        'voice' => 'test-voice',
        'input' => 'hello',
        'response_format' => 'mp3'
      )
    end
  end
end
