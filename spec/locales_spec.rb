require_relative '../locales'

RSpec.describe 'locales' do
  let(:english_message) { double('message', from: double('from', language_code: 'en')) }
  let(:russian_message) { double('message', from: double('from', language_code: 'ru')) }
  let(:unsupported_message) { double('message', from: double('from', language_code: 'fr')) }
  let(:message_without_lang) { double('message', from: nil) }
  
  describe 'LOCALES constant' do
    it 'contains English translations' do
      expect(LOCALES['en']).to be_a(Hash)
      expect(LOCALES['en'][:start]).to eq("Send me a YouTube, VK, or RuTube video/playlist link, I'll return MP3.")
    end
    
    it 'contains Russian translations' do
      expect(LOCALES['ru']).to be_a(Hash)
      expect(LOCALES['ru'][:start]).to eq('Пришли ссылку на видео или плейлист YouTube, VK или RuTube, я верну MP3.')
    end
  end
  
  describe '#t function' do
    context 'with English language' do
      it 'returns English text for static key' do
        result = t(english_message, :start)
        expect(result).to eq("Send me a YouTube, VK, or RuTube video/playlist link, I'll return MP3.")
      end
      
      it 'returns English text for all static keys' do
        expect(t(english_message, :received)).to eq('Got the link. Preparing MP3… This may take a while.')
        expect(t(english_message, :failed)).to eq('Could not fetch items. Please check the link.')
        expect(t(english_message, :progress)).to eq('Progress:')
        expect(t(english_message, :done)).to eq('Done ✅')
      end
      
      it 'executes proc for dynamic key' do
        result = t(english_message, :processing, 2, 5, 'http://example.com')
        expect(result).to eq('Processing 2/5: http://example.com')
      end
    end
    
    context 'with Russian language' do
      it 'returns Russian text for static key' do
        result = t(russian_message, :start)
        expect(result).to eq('Пришли ссылку на видео или плейлист YouTube, VK или RuTube, я верну MP3.')
      end
      
      it 'returns Russian text for all static keys' do
        expect(t(russian_message, :received)).to eq('Принял ссылку. Готовлю MP3… Это может занять время.')
        expect(t(russian_message, :failed)).to eq('Не удалось получить элементы. Проверь ссылку.')
        expect(t(russian_message, :progress)).to eq('Прогресс:')
        expect(t(russian_message, :done)).to eq('Готово ✅')
      end
      
      it 'executes proc for dynamic key' do
        result = t(russian_message, :processing, 2, 5, 'http://example.com')
        expect(result).to eq('Обработка 2/5: http://example.com')
      end
    end
    
    context 'with unsupported language' do
      it 'falls back to English' do
        result = t(unsupported_message, :start)
        expect(result).to eq("Send me a YouTube, VK, or RuTube video/playlist link, I'll return MP3.")
      end
    end
    
    context 'without language information' do
      it 'falls back to English' do
        result = t(message_without_lang, :start)
        expect(result).to eq("Send me a YouTube, VK, or RuTube video/playlist link, I'll return MP3.")
      end
    end
    
    context 'with missing key' do
      it 'returns nil for unknown key' do
        result = t(english_message, :unknown_key)
        expect(result).to be_nil
      end
    end
    
    context 'proc execution' do
      it 'passes arguments correctly to proc' do
        # Test the processing proc with different arguments
        result1 = t(english_message, :processing, 1, 10, 'http://test1.com')
        result2 = t(english_message, :processing, 5, 100, 'http://test2.com')
        
        expect(result1).to eq('Processing 1/10: http://test1.com')
        expect(result2).to eq('Processing 5/100: http://test2.com')
      end
    end
  end
  
  describe 'translation completeness' do
    it 'has same keys for both languages' do
      en_keys = LOCALES['en'].keys.sort
      ru_keys = LOCALES['ru'].keys.sort
      
      expect(en_keys).to eq(ru_keys)
    end
    
    it 'has all required translation keys' do
      required_keys = [
        :start, :files_uploads_issue, :received, :failed, :processing,
        :progress, :done, :long_video_message, :lets_convert_message,
        :splitting_audio, :share, :share_button, :shared_text, :share_action_text,
        :send_failed, :text_share_btn, :stop_button, :stop_ready, :stopping,
        :stopped, :already_downloading, :download_in_progress, :stop_not_found,
        :playlist_limited, :server_busy, :download_failed, :language_set,
        :language_usage, :material_saved, :no_material, :ai_not_configured,
        :content_storage_unavailable, :ai_processing, :ai_busy, :ai_failed,
        :checking_subtitles, :preparing_transcription_audio, :transcribing_part,
        :analyzing_transcript, :transcript_processing, :transcript_ready, :transcript_file_ready, :no_transcript,
        :transcription_in_progress, :unsupported_youtube_source,
        :unsupported_media, :ask_usage, :ask_not_allowed, :ask_unrelated,
        :make_audio_button, :audio_done, :audio_done_truncated, :transcript_button, :transcript_file_button,
        :summary_button, :thinking_card_button, :ask_button, :save_button,
        :ask_prompt
      ]
      
      en_keys = LOCALES['en'].keys.sort
      expect(en_keys).to contain_exactly(*required_keys)
    end
  end

  describe 'splitting_audio message' do
    it 'renders English text without promising a part count' do
      expect(t(english_message, :splitting_audio, 3)).to eq("The audio is huge. I’ll split it into smaller parts and send them one by one.")
    end

    it 'renders Russian text without promising a part count' do
      expect(t(russian_message, :splitting_audio, 2)).to eq("Аудио слишком большое. Разделю его на меньшие части и отправлю по очереди.")
    end
  end
end
