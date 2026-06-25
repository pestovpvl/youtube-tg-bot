require 'tmpdir'
require_relative '../youtube_downloader'

RSpec.describe YouTubeDownloader do
  let(:bot) { double('bot', api: double('api')) }
  let(:chat_id) { 12345 }
  let(:downloader) { described_class.new(bot, chat_id) }
  
  describe '#initialize' do
    it 'sets bot and chat_id' do
      expect(downloader.instance_variable_get(:@bot)).to eq(bot)
      expect(downloader.instance_variable_get(:@chat_id)).to eq(chat_id)
    end
  end
  
  describe '#urls_from' do
    context 'with playlist URL' do
      it 'returns array of video URLs for valid playlist' do
        allow(downloader).to receive(:playlist?).and_return(true)
        allow(downloader).to receive(:fetch_playlist_video_urls).and_return([
          'https://www.youtube.com/watch?v=abc123',
          'https://www.youtube.com/watch?v=def456'
        ])
        
        result = downloader.urls_from('https://www.youtube.com/playlist?list=PL123')
        expect(result).to contain_exactly(
          'https://www.youtube.com/watch?v=abc123',
          'https://www.youtube.com/watch?v=def456'
        )
      end
    end
    
    context 'with single video URL' do
      it 'returns array with single URL' do
        allow(downloader).to receive(:playlist?).and_return(false)
        
        result = downloader.urls_from('https://www.youtube.com/watch?v=abc123')
        expect(result).to eq(['https://www.youtube.com/watch?v=abc123'])
        expect(downloader.playlist_truncated?).to be(false)
        expect(downloader.playlist_total).to eq(0)
        expect(downloader.playlist_raw_total).to eq(0)
      end
    end
  end
  
  describe '#playlist?' do
    it 'returns true for playlist URL' do
      expect(downloader.send(:playlist?, 'https://www.youtube.com/playlist?list=PL123')).to be true
    end
    
    it 'returns true for video with playlist parameter' do
      expect(downloader.send(:playlist?, 'https://www.youtube.com/watch?v=abc123&list=PL123')).to be true
    end
    
    it 'returns false for single video' do
      expect(downloader.send(:playlist?, 'https://www.youtube.com/watch?v=abc123')).to be false
    end
  end
  
  describe '#tmp_dir' do
    it 'creates a directory under downloads' do
      allow(FileUtils).to receive(:mkdir_p)
      allow(SecureRandom).to receive(:hex).with(6).and_return('abc123')
      
      result = downloader.send(:tmp_dir)
      expect(result).to eq('downloads/abc123')
    end
  end
  
  describe '#cookie_flags' do
    before do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('YTDLP_COOKIES_FILE').and_return(nil)
      allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return(nil)
    end

    context 'with YTDLP_COOKIES_FILE set and exists' do
      it 'returns cookies file flag' do
        allow(ENV).to receive(:[]).with('YTDLP_COOKIES_FILE').and_return('/tmp/cookies.txt')
        allow(File).to receive(:exist?).with('/tmp/cookies.txt').and_return(true)
        allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return(nil)
        expect(downloader.send(:cookie_flags)).to eq(['--cookies', '/tmp/cookies.txt'])
      end

      it 'falls back when file missing' do
        allow(ENV).to receive(:[]).with('YTDLP_COOKIES_FILE').and_return('/tmp/missing.txt')
        allow(File).to receive(:exist?).with('/tmp/missing.txt').and_return(false)
        allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return('firefox')
        expect(downloader.send(:cookie_flags)).to eq(['--cookies-from-browser', 'firefox'])
      end
    end

    context 'with empty cookies file env' do
      it 'falls back to browser when empty string' do
        allow(ENV).to receive(:[]).with('YTDLP_COOKIES_FILE').and_return('')
        allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return('chrome')
        expect(downloader.send(:cookie_flags)).to eq(['--cookies-from-browser', 'chrome'])
      end

      it 'falls back to browser when whitespace string' do
        allow(ENV).to receive(:[]).with('YTDLP_COOKIES_FILE').and_return('   ')
        allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return('chrome')
        expect(downloader.send(:cookie_flags)).to eq(['--cookies-from-browser', 'chrome'])
      end
    end

    context 'with YTDLP_BROWSER set' do
      before { allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return('firefox') }
      
      it 'returns browser cookie flags' do
        expect(downloader.send(:cookie_flags)).to eq(['--cookies-from-browser', 'firefox'])
      end
    end
    
    context 'with YTDLP_BROWSER set to none' do
      before { allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return('none') }
      
      it 'returns empty array' do
        expect(downloader.send(:cookie_flags)).to eq([])
      end
    end
    
    context 'without YTDLP_BROWSER' do
      before { allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return(nil) }
      
      it 'returns default browser flags when not root' do
        allow(Process).to receive(:uid).and_return(1000)
        expect(downloader.send(:cookie_flags)).to eq(['--cookies-from-browser', 'chrome'])
      end
      
      it 'returns empty array when root' do
        allow(Process).to receive(:uid).and_return(0)
        expect(downloader.send(:cookie_flags)).to eq([])
      end
    end
  end
  
  describe '#http_403?' do
    it 'returns true for HTTP 403 error' do
      expect(downloader.send(:http_403?, 'HTTP Error 403: Forbidden')).to be true
    end
    
    it 'returns false for other errors' do
      expect(downloader.send(:http_403?, 'HTTP Error 404: Not Found')).to be false
    end
    
    it 'returns nil for nil input' do
      expect(downloader.send(:http_403?, nil)).to be_nil
    end
  end

  describe '#missing_js_runtime?' do
    it 'returns true for missing runtime message' do
      output = 'WARNING: No supported JavaScript runtime could be found'
      expect(downloader.send(:missing_js_runtime?, output)).to be true
    end

    it 'returns false for deprecated no-JS-runtime message alone' do
      output = 'YouTube extraction without a JS runtime has been deprecated'
      expect(downloader.send(:missing_js_runtime?, output)).to be false
    end

    it 'returns false for unrelated output' do
      output = 'HTTP Error 404: Not Found'
      expect(downloader.send(:missing_js_runtime?, output)).to be false
    end

    it 'returns false for empty input' do
      expect(downloader.send(:missing_js_runtime?, '')).to be false
    end

    it 'returns false for nil input' do
      expect(downloader.send(:missing_js_runtime?, nil)).to be false
    end
  end

  describe '#cookies_invalid?' do
    it 'returns true for invalid cookies message' do
      output = 'WARNING: [youtube] The provided YouTube account cookies are no longer valid.'
      expect(downloader.send(:cookies_invalid?, output)).to be true
    end

    it 'returns false for unrelated output' do
      output = 'HTTP Error 404: Not Found'
      expect(downloader.send(:cookies_invalid?, output)).to be false
    end

    it 'returns false for empty input' do
      expect(downloader.send(:cookies_invalid?, '')).to be false
    end

    it 'returns false for nil input' do
      expect(downloader.send(:cookies_invalid?, nil)).to be false
    end
  end

  describe '#challenge_solver_failed?' do
    it 'returns true for challenge solver failure message' do
      output = 'WARNING: [youtube] n challenge solving failed: Some formats may be missing.'
      expect(downloader.send(:challenge_solver_failed?, output)).to be true
    end

    it 'returns false for unrelated output' do
      output = 'HTTP Error 404: Not Found'
      expect(downloader.send(:challenge_solver_failed?, output)).to be false
    end

    it 'returns false for empty input' do
      expect(downloader.send(:challenge_solver_failed?, '')).to be false
    end

    it 'returns false for nil input' do
      expect(downloader.send(:challenge_solver_failed?, nil)).to be false
    end
  end

  describe '#reloadable_session_error?' do
    it 'returns true for page reload message' do
      output = 'ERROR: [youtube] abc123: The page needs to be reloaded.'
      expect(downloader.send(:reloadable_session_error?, output)).to be true
    end

    it 'returns true for unplayable playability status' do
      output = '[debug] [youtube] abc123: web player response playability status: UNPLAYABLE'
      expect(downloader.send(:reloadable_session_error?, output)).to be true
    end

    it 'returns false for unrelated output' do
      expect(downloader.send(:reloadable_session_error?, 'HTTP Error 404')).to be false
    end
  end
  
  describe '#failure_message' do
    it 'returns generic message for nil error' do
      expect(downloader.send(:failure_message, nil)).to eq('yt-dlp failed to download the audio.')
    end
    
    it 'returns specific message for images only error' do
      error = 'ERROR: Only images are available for download'
      result = downloader.send(:failure_message, error)
      expect(result).to include('YouTube only exposed image formats')
    end

    it 'returns specific message when JavaScript runtime is missing' do
      error = 'WARNING: No supported JavaScript runtime could be found.'
      result = downloader.send(:failure_message, error)
      expect(result).to include('Install Node.js')
    end

    it 'returns specific message for YouTube bot challenge' do
      error = "ERROR: Sign in to confirm you're not a bot"
      result = downloader.send(:failure_message, error)
      expect(result).to include('requires sign-in or bot verification')
    end

    it 'returns specific message for invalid cookies' do
      error = 'WARNING: [youtube] The provided YouTube account cookies are no longer valid.'
      result = downloader.send(:failure_message, error)
      expect(result).to include('cookies are invalid or expired')
    end

    it 'returns specific message for reloadable session errors' do
      error = 'ERROR: [youtube] abc123: The page needs to be reloaded.'
      result = downloader.send(:failure_message, error)
      expect(result).to include('current playback session')
    end

    it 'returns specific message for challenge solver failures' do
      error = 'WARNING: [youtube] n challenge solving failed: Some formats may be missing.'
      result = downloader.send(:failure_message, error)
      expect(result).to include('challenge solver failed')
    end
    
    it 'returns original error message for other errors' do
      error = 'Some other error'
      expect(downloader.send(:failure_message, error)).to eq(error)
    end

    it 'normalizes binary stderr before returning a failure message' do
      error = "WARNING: [youtube] bad byte \xFF".b
      result = downloader.send(:failure_message, error)

      expect(result).to be_a(String)
      expect(result.encoding).to eq(Encoding::UTF_8)
      expect(result).to include('bad byte')
    end
  end

  describe '#normalize_error' do
    it 'returns a UTF-8 string for binary stderr and does not mutate the original object' do
      error = "WARNING: [youtube] bad byte \xFF".b
      original_encoding = error.encoding

      result = downloader.send(:normalize_error, error)

      expect(result).to be_a(String)
      expect(result.encoding).to eq(Encoding::UTF_8)
      expect(result).to include('bad byte')
      expect(error.encoding).to eq(original_encoding)
    end

    it 'preserves valid UTF-8 bytes tagged as ASCII-8BIT' do
      error = "WARNING: [youtube] résumé €".dup.force_encoding(Encoding::ASCII_8BIT)

      result = downloader.send(:normalize_error, error)

      expect(result).to eq("WARNING: [youtube] résumé €")
      expect(result.encoding).to eq(Encoding::UTF_8)
    end
  end
  
  describe '#entry_to_url' do
    it 'converts URL entry to URL' do
      entry = { 'url' => 'https://www.youtube.com/watch?v=abc123' }
      expect(downloader.send(:entry_to_url, entry)).to eq('https://www.youtube.com/watch?v=abc123')
    end
    
    it 'converts ID entry to URL' do
      entry = { 'id' => 'abc123' }
      expect(downloader.send(:entry_to_url, entry)).to eq('https://www.youtube.com/watch?v=abc123')
    end
    
    it 'returns nil for missing url and id' do
      entry = {}
      expect(downloader.send(:entry_to_url, entry)).to be_nil
    end

    it 'returns nil for nil entry' do
      expect(downloader.send(:entry_to_url, nil)).to be_nil
    end

    it 'returns nil for empty id' do
      entry = { 'id' => '' }
      expect(downloader.send(:entry_to_url, entry)).to be_nil
    end

    it 'returns nil for blank url' do
      entry = { 'url' => '   ' }
      expect(downloader.send(:entry_to_url, entry)).to be_nil
    end

    it 'returns nil for string entry' do
      entry = 'abc123'
      expect(downloader.send(:entry_to_url, entry)).to be_nil
    end

    it 'returns nil for array entry' do
      entry = ['id']
      expect(downloader.send(:entry_to_url, entry)).to be_nil
    end

    it 'returns nil for integer entry' do
      entry = 123
      expect(downloader.send(:entry_to_url, entry)).to be_nil
    end
  end

  describe '#fetch_playlist_video_urls' do
    it 'tracks truncation and total when over limit' do
      stub_const('YouTubeDownloader::MAX_PLAYLIST_ITEMS', 2)
      entries = [{ 'id' => 'a1' }, { 'id' => 'b2' }, { 'id' => 'c3' }]
      json = { 'entries' => entries }.to_json
      status = instance_double(Process::Status, success?: true)
      allow(downloader).to receive(:run_cmd).and_return([json, '', status])

      urls = downloader.send(:fetch_playlist_video_urls, 'https://example.com/playlist')
      expect(urls.size).to eq(2)
      expect(downloader.playlist_truncated?).to be(true)
      expect(downloader.playlist_total).to eq(2)
      expect(downloader.playlist_raw_total).to eq(3)
    end

    it 'does not mark truncation when under limit' do
      stub_const('YouTubeDownloader::MAX_PLAYLIST_ITEMS', 5)
      entries = [{ 'id' => 'a1' }, { 'id' => 'b2' }]
      json = { 'entries' => entries }.to_json
      status = instance_double(Process::Status, success?: true)
      allow(downloader).to receive(:run_cmd).and_return([json, '', status])

      urls = downloader.send(:fetch_playlist_video_urls, 'https://example.com/playlist')
      expect(urls.size).to eq(2)
      expect(downloader.playlist_truncated?).to be(false)
      expect(downloader.playlist_total).to eq(2)
      expect(downloader.playlist_raw_total).to eq(2)
    end

    it 'filters out nil URLs and nil entries' do
      stub_const('YouTubeDownloader::MAX_PLAYLIST_ITEMS', 10)
      entries = [
        { 'id' => 'a1' },
        {},
        nil,
        { 'url' => 'https://www.youtube.com/watch?v=b2' }
      ]
      json = { 'entries' => entries }.to_json
      status = instance_double(Process::Status, success?: true)
      allow(downloader).to receive(:run_cmd).and_return([json, '', status])

      urls = downloader.send(:fetch_playlist_video_urls, 'https://example.com/playlist')
      expect(urls).to eq([
        'https://www.youtube.com/watch?v=a1',
        'https://www.youtube.com/watch?v=b2'
      ])
    end

    it 'removes duplicate URLs from the result' do
      stub_const('YouTubeDownloader::MAX_PLAYLIST_ITEMS', 10)
      entries = [
        { 'id' => 'dup' },
        { 'id' => 'dup' },
        { 'url' => 'https://www.youtube.com/watch?v=dup' }
      ]
      json = { 'entries' => entries }.to_json
      status = instance_double(Process::Status, success?: true)
      allow(downloader).to receive(:run_cmd).and_return([json, '', status])

      urls = downloader.send(:fetch_playlist_video_urls, 'https://example.com/playlist')
      expect(urls).to eq(['https://www.youtube.com/watch?v=dup'])
    end
  end

  describe '#attempt_fallbacks' do
    it 'uses tv fallback when cookies are present' do
      args = ['--cookies', '/tmp/c.txt', '--foo', 'https://www.youtube.com/watch?v=abc123']
      expect(downloader.send(:attempt_fallbacks, args)).to eq([
        ['--cookies', '/tmp/c.txt', '--foo', '--extractor-args', 'youtube:player_client=tv', 'https://www.youtube.com/watch?v=abc123']
      ])
    end

    it 'uses android and ios fallbacks when cookies are not present' do
      args = ['--foo', 'bar', 'https://www.youtube.com/watch?v=abc123']
      expect(downloader.send(:attempt_fallbacks, args)).to eq([
        ['--foo', 'bar', '--extractor-args', 'youtube:player_client=android', 'https://www.youtube.com/watch?v=abc123'],
        ['--foo', 'bar', '--extractor-args', 'youtube:player_client=ios', 'https://www.youtube.com/watch?v=abc123']
      ])
    end
  end

  describe '#cookie_flags_present?' do
    it 'returns true when --cookies is present' do
      expect(downloader.send(:cookie_flags_present?, ['--cookies', '/tmp/c.txt'])).to be true
    end

    it 'returns true when --cookies-from-browser is present' do
      expect(downloader.send(:cookie_flags_present?, ['--cookies-from-browser', 'chrome'])).to be true
    end

    it 'returns false when no cookie flags are present' do
      expect(downloader.send(:cookie_flags_present?, ['--foo', 'bar'])).to be false
    end
  end

  describe '#without_cookie_flags' do
    it 'removes browser cookies flag' do
      args = ['--cookies-from-browser', 'chrome', '--foo']
      expect(downloader.send(:without_cookie_flags, args)).to eq(['--foo'])
    end

    it 'removes cookies file flag' do
      args = ['--cookies', '/tmp/c.txt', '--bar']
      expect(downloader.send(:without_cookie_flags, args)).to eq(['--bar'])
    end
  end

  describe '#download_mp3' do
    let(:api) { instance_double('api', send_message: nil) }
    let(:bot) { double('bot', api: api) }
    let(:success_status) { instance_double(Process::Status, success?: true) }
    let(:failure_status) { instance_double(Process::Status, success?: false) }

    before do
      allow(downloader).to receive(:js_runtime).and_return('node')
    end

    it 'tries without cookies first and then retries with cookies' do
      allow(downloader).to receive(:tmp_dir).and_return('downloads/test123')
      allow(downloader).to receive(:cookie_flags).and_return(['--cookies', '/tmp/cookies.txt'])
      allow(Dir).to receive(:glob).and_return(['downloads/test123/file.mp3'])
      expect(downloader).to receive(:warn).with('Retrying yt-dlp download with cookies after unauthenticated attempt failed')

      first_error = 'ERROR: Sign in to confirm you are not a bot'
      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', first_error, failure_status])

      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        '--cookies', '/tmp/cookies.txt', 'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', '', success_status])

      result = downloader.download_mp3('https://www.youtube.com/watch?v=abc123')
      expect(result).to eq(['downloads/test123/file.mp3'])
    end

    it 'retries without cookies on reloadable session errors after cookie retry' do
      allow(downloader).to receive(:tmp_dir).and_return('downloads/test123')
      allow(downloader).to receive(:cookie_flags).and_return(['--cookies', '/tmp/cookies.txt'])
      allow(Dir).to receive(:glob).and_return(['downloads/test123/file.mp3'])
      allow(downloader).to receive(:warn).with('Retrying yt-dlp download with cookies after unauthenticated attempt failed')
      expect(downloader).to receive(:warn).with('Retrying yt-dlp download without cookies due to invalid YouTube session state')

      first_error = 'ERROR: Sign in to confirm you are not a bot'
      second_error = 'ERROR: [youtube] abc123: The page needs to be reloaded.'

      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', first_error, failure_status])

      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        '--cookies', '/tmp/cookies.txt', 'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', second_error, failure_status])

      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', '', success_status])

      result = downloader.download_mp3('https://www.youtube.com/watch?v=abc123')
      expect(result).to eq(['downloads/test123/file.mp3'])
    end

    it 'retries without cookies using the last attempted fallback args' do
      allow(downloader).to receive(:tmp_dir).and_return('downloads/test123')
      allow(downloader).to receive(:cookie_flags).and_return(['--cookies', '/tmp/cookies.txt'])
      allow(Dir).to receive(:glob).and_return(['downloads/test123/file.mp3'])
      allow(downloader).to receive(:warn).with('Retrying yt-dlp download with cookies after unauthenticated attempt failed')
      allow(downloader).to receive(:warn).with('Retrying yt-dlp download with alternate extractor args due to HTTP 403')
      allow(downloader).to receive(:warn).with('Retrying yt-dlp download without cookies due to invalid YouTube session state')

      first_error = 'ERROR: Sign in to confirm you are not a bot'
      second_error = 'HTTP Error 403: Forbidden'
      third_error = 'ERROR: [youtube] abc123: The page needs to be reloaded.'

      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', first_error, failure_status])

      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        '--cookies', '/tmp/cookies.txt', 'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', second_error, failure_status])

      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        '--cookies', '/tmp/cookies.txt', '--extractor-args', 'youtube:player_client=tv',
        'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', third_error, failure_status])

      expect(downloader).to receive(:run_cmd).with(
        'yt-dlp', '--ignore-errors', '--no-progress', '--js-runtimes', 'node',
        '--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0',
        '-o', 'downloads/test123/%(title)s.%(ext)s', '--no-playlist',
        '--extractor-args', 'youtube:player_client=tv', 'https://www.youtube.com/watch?v=abc123'
      ).and_return(['', '', success_status])

      result = downloader.download_mp3('https://www.youtube.com/watch?v=abc123')
      expect(result).to eq(['downloads/test123/file.mp3'])
    end
  end

  describe '#download_audio_for_transcription' do
    let(:success_status) { instance_double(Process::Status, success?: true) }

    it 'removes the temporary directory and raises when yt-dlp produces no MP3' do
      dir = Dir.mktmpdir
      allow(downloader).to receive(:tmp_dir).and_return(dir)
      allow(downloader).to receive(:cookie_flags).and_return([])
      allow(downloader).to receive(:run_cmd).and_return(['', '', success_status])
      allow(downloader).to receive(:warn)

      expect { downloader.download_audio_for_transcription('https://www.youtube.com/watch?v=abc123') }
        .to raise_error('yt-dlp did not produce an MP3 audio file.')
      expect(File.exist?(dir)).to be(false)
    ensure
      FileUtils.remove_entry(dir) if dir && File.exist?(dir)
    end
  end
end
