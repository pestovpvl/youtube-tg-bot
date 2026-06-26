require 'fileutils'
require_relative '../ai_thinking_service'

RSpec.describe AIThinkingService do
  let(:service) do
    described_class.new(
      api_key: 'test-key',
      text_model: 'test-text-model',
      tts_model: 'test-tts-model',
      tts_voice: 'verse'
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

    it 'normalizes binary-tagged material fields before building the prompt' do
      binary_material = material.merge(
        'title' => "Résumé".dup.force_encoding(Encoding::ASCII_8BIT),
        'transcript' => "Привет из видео".dup.force_encoding(Encoding::ASCII_8BIT)
      )
      binary_outputs = [
        {
          'output_type' => "summary".b,
          'content_text' => "Прошлый вывод".dup.force_encoding(Encoding::ASCII_8BIT)
        }
      ]
      stub_request(:post, 'https://api.openai.com/v1/chat/completions')
        .to_return(
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: { choices: [{ message: { content: 'Summary text' } }] }.to_json
        )

      expect { service.summarize(binary_material, lang: 'en', outputs: binary_outputs) }
        .not_to raise_error

      prompt = last_request_body.dig('messages', 1, 'content')
      expect(prompt.encoding).to eq(Encoding::UTF_8)
      expect(prompt).to include('Résumé', 'Привет из видео', 'Прошлый вывод')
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

    it 'analyzes every chunk of a long transcript before the final summary' do
      original_max = ENV['AI_MAX_CONTEXT_CHARS']
      original_chunk = ENV['AI_ANALYSIS_CHUNK_CHARS']
      ENV['AI_MAX_CONTEXT_CHARS'] = '1000'
      ENV['AI_ANALYSIS_CHUNK_CHARS'] = '500'
      long_material = material.merge('cleaned_text' => "#{'a' * 600}#{'z' * 600}")
      responses = [
        { choices: [{ message: { content: 'notes-a' } }] }.to_json,
        { choices: [{ message: { content: 'notes-z' } }] }.to_json,
        { choices: [{ message: { content: 'notes-extra' } }] }.to_json,
        { choices: [{ message: { content: 'Final summary' } }] }.to_json
      ]
      stub_request(:post, 'https://api.openai.com/v1/chat/completions')
        .to_return(*responses.map { |body| { status: 200, headers: { 'Content-Type' => 'application/json' }, body: body } })

      result = service.summarize(long_material, lang: 'en')

      expect(result).to eq('Final summary')
      requests = WebMock::RequestRegistry.instance.requested_signatures.hash.keys
      contents = requests.map { |request| JSON.parse(request.body).dig('messages', 1, 'content') }
      expect(contents.join).to include('a' * 100)
      expect(contents.join).to include('z' * 100)
      expect(contents.last).to include('notes-a')
      expect(contents.last).to include('notes-z')
    ensure
      ENV['AI_MAX_CONTEXT_CHARS'] = original_max
      ENV['AI_ANALYSIS_CHUNK_CHARS'] = original_chunk
    end

    it 'stops reducing when the model does not shrink intermediate notes' do
      original_max = ENV['AI_MAX_CONTEXT_CHARS']
      original_chunk = ENV['AI_ANALYSIS_CHUNK_CHARS']
      ENV['AI_MAX_CONTEXT_CHARS'] = '1000'
      ENV['AI_ANALYSIS_CHUNK_CHARS'] = '500'
      oversized_notes = 'n' * 600

      stub_request(:post, 'https://api.openai.com/v1/chat/completions')
        .to_return(
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: { choices: [{ message: { content: oversized_notes } }] }.to_json
        )

      result = service.send(:reduce_notes, [oversized_notes, oversized_notes], material, 'en')

      expect(result.length).to eq(1_000)
      expect(result).to start_with('Part 1:')
      expect(WebMock::RequestRegistry.instance.requested_signatures.hash.values.sum).to eq(3)
    ensure
      ENV['AI_MAX_CONTEXT_CHARS'] = original_max
      ENV['AI_ANALYSIS_CHUNK_CHARS'] = original_chunk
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
    it 'converts text to an mp3 file using the configured TTS model and voice' do
      stub = stub_request(:post, 'https://api.openai.com/v1/audio/speech')
             .to_return(status: 200, body: "MP3DATA\xFF".b)

      path = service.speech_to_file('Read this text aloud', title: 'My Material')

      expect(path).to match(%r{\Adownloads/tts/My-Material-[0-9a-f]+\.mp3\z})
      expect(File.binread(path)).to eq("MP3DATA\xFF".b)
      expect(stub).to have_been_requested
      request_body = last_request_body
      expect(request_body['model']).to eq('test-tts-model')
      expect(request_body['voice']).to eq('verse')
      expect(request_body['input']).to eq('Read this text aloud')
      expect(request_body['response_format']).to eq('mp3')
    ensure
      FileUtils.rm_f(path) if path
    end

    it 'raises when text is blank' do
      expect { service.speech_to_file('   ') }
        .to raise_error('No text is available for text-to-speech')
    end

    it 'raises a concise error when OpenAI TTS returns an error' do
      stub_request(:post, 'https://api.openai.com/v1/audio/speech')
        .to_return(status: 400, body: 'bad request')

      expect { service.speech_to_file('hello') }
        .to raise_error(/OpenAI TTS failed: 400 bad request/)
    end

    it 'normalizes binary TTS error bodies before raising' do
      stub_request(:post, 'https://api.openai.com/v1/audio/speech')
        .to_return(status: 400, body: "bad \xFF".b)

      expect { service.speech_to_file('hello') }
        .to raise_error do |error|
          expect(error.message.encoding).to eq(Encoding::UTF_8)
          expect(error.message).to include('OpenAI TTS failed: 400 bad')
        end
    end

    it 'exposes the exact text prefix sent to text-to-speech' do
      long_text = "#{'a' * AIThinkingService::MAX_TTS_INPUT_CHARS}tail"

      input = service.tts_input(long_text)

      expect(input.length).to eq(AIThinkingService::MAX_TTS_INPUT_CHARS)
      expect(input).not_to include('tail')
    end
  end
end
