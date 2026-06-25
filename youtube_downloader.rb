require 'open3'
require 'json'
require 'securerandom'
require 'fileutils'

class YouTubeDownloader
  def initialize(bot, chat_id)
    @bot = bot
    @chat_id = chat_id
    @playlist_truncated = false
    @playlist_total = 0
    @playlist_raw_total = 0
  end
  MAX_PLAYLIST_ITEMS = (ENV['MAX_PLAYLIST_ITEMS'] || 50).to_i
  YTDLP = 'yt-dlp'
  DEFAULT_BROWSER = 'chrome'
  FALLBACK_ANDROID_ARGS = ['--extractor-args', 'youtube:player_client=android']
  FALLBACK_IOS_ARGS = ['--extractor-args', 'youtube:player_client=ios']
  FALLBACK_TV_ARGS = ['--extractor-args', 'youtube:player_client=tv']

  def urls_from(url)
    if playlist?(url)
      fetch_playlist_video_urls(url)
    else
      @playlist_truncated = false
      @playlist_total = 0
      @playlist_raw_total = 0
      [url]
    end
  end

  def download_mp3(url)
    download_audio(url, notify: true)
  end

  def download_audio_for_transcription(url)
    download_audio(url, notify: false)
  end

  def playlist_truncated?
    @playlist_truncated
  end

  def playlist_total
    @playlist_total
  end

  def playlist_raw_total
    @playlist_raw_total
  end

  private

  def download_audio(url, notify:)
    dir = tmp_dir
    template = File.join(dir, '%(title)s.%(ext)s')
    base_args = common_flags + ['-o', template, '--no-playlist']
    available_cookie_flags = cookie_flags
    cookie_args = append_flags(base_args + [url], available_cookie_flags)
    current_args = base_args + [url]
    _out, err, status = run_cmd(YTDLP, *current_args)
    err = normalize_error(err)
    unless status.success?
      if !available_cookie_flags.empty?
        warn 'Retrying yt-dlp download with cookies after unauthenticated attempt failed'
        current_args = cookie_args
        _out, err, status = run_cmd(YTDLP, *current_args)
        err = normalize_error(err)
      end

      if !status.success? && http_403?(err)
        warn 'Retrying yt-dlp download with alternate extractor args due to HTTP 403'
        attempt_fallbacks(current_args).each do |fallback_args|
          current_args = fallback_args
          _out, err, status = run_cmd(YTDLP, *fallback_args)
          err = normalize_error(err)
          break if status.success?
        end
      end

      if !status.success? && reloadable_session_error?(err) && cookie_flags_present?(current_args)
        warn 'Retrying yt-dlp download without cookies due to invalid YouTube session state'
        current_args = without_cookie_flags(current_args)
        _out, err, status = run_cmd(YTDLP, *current_args)
        err = normalize_error(err)
      end

      unless status.success?
        warn "yt-dlp failed: #{err}"
        @bot.api.send_message(chat_id: @chat_id, text: failure_message(err)) if notify && @bot
        FileUtils.remove_entry(dir) if File.exist?(dir)
        raise failure_message(err) unless notify
        return
      end
    end
    files = Dir.glob(File.join(dir, '*.mp3'))
    return files unless files.empty?

    message = 'yt-dlp did not produce an MP3 audio file.'
    warn message
    FileUtils.remove_entry(dir) if File.exist?(dir)
    @bot.api.send_message(chat_id: @chat_id, text: message) if notify && @bot
    raise message unless notify

    nil
  end

  def run_cmd(*cmd)
    Open3.capture3(*cmd)
  end

  def cookie_flags
    cookies_file = ENV['YTDLP_COOKIES_FILE']&.strip
    if cookies_file && !cookies_file.empty? && File.exist?(cookies_file)
      return ['--cookies', cookies_file]
    end

    browser = ENV['YTDLP_BROWSER']&.strip
    browser = default_browser if browser.to_s.empty?
    return [] unless browser

    normalized = browser.downcase
    return [] if %w[none disable disabled false].include?(normalized)

    ['--cookies-from-browser', browser]
  end

  def http_403?(output)
    output&.include?('HTTP Error 403')
  end

  def attempt_fallbacks(args)
    if cookie_flags_present?(args)
      [append_flags(args, FALLBACK_TV_ARGS)]
    else
      [
        append_flags(args, FALLBACK_ANDROID_ARGS),
        append_flags(args, FALLBACK_IOS_ARGS)
      ]
    end
  end

  def failure_message(err)
    err = normalize_error(err)
    return 'yt-dlp failed to download the audio.' if err.empty?
    if cookies_invalid?(err)
      return 'YouTube cookies are invalid or expired. Refresh cookies and configure YTDLP_COOKIES_FILE or YTDLP_BROWSER.'
    end
    if reloadable_session_error?(err)
      return 'YouTube rejected the current playback session. Refresh cookies or retry without cookies.'
    end
    if bot_challenge?(err)
      return 'YouTube requires sign-in or bot verification. Provide valid cookies via YTDLP_COOKIES_FILE or YTDLP_BROWSER and retry.'
    end
    if challenge_solver_failed?(err)
      return 'YouTube challenge solver failed. Ensure Node.js 20+ is available and update yt-dlp (preferably nightly builds) in the runtime image.'
    end
    if missing_js_runtime?(err)
      return 'No supported JavaScript runtime found for yt-dlp. Install Node.js in the runtime environment and retry.'
    end
    if err.include?('Only images are available for download')
      'YouTube only exposed image formats for this URL. The video might be blocked or require a logged-in session.'
    else
      err
    end
  end

  def missing_js_runtime?(output)
    output = normalize_error(output)
    return false if output.empty?

    output.include?('No supported JavaScript runtime could be found')
  end

  def bot_challenge?(output)
    output = normalize_error(output)
    return false if output.empty?

    output.include?("Sign in to confirm you’re not a bot") ||
      output.include?("Sign in to confirm you're not a bot")
  end

  def cookies_invalid?(output)
    output = normalize_error(output)
    return false if output.empty?

    output.include?('The provided YouTube account cookies are no longer valid')
  end

  def challenge_solver_failed?(output)
    output = normalize_error(output)
    return false if output.empty?

    output.include?('challenge solving failed')
  end

  def reloadable_session_error?(output)
    output = normalize_error(output)
    return false if output.empty?

    output.include?('The page needs to be reloaded') ||
      output.include?('playability status: UNPLAYABLE')
  end

  def common_flags
    [
      '--ignore-errors',
      '--no-progress',
      '--js-runtimes', js_runtime,
      '--extract-audio',
      '--audio-format', 'mp3',
      '--audio-quality', '0'
    ]
  end

  def js_runtime
    configured = ENV['YTDLP_JS_RUNTIME']&.strip
    return configured unless configured.nil? || configured.empty?

    'node'
  end

  def cookie_flags_present?(args)
    args.include?('--cookies') || args.include?('--cookies-from-browser')
  end

  def without_cookie_flags(args)
    pruned = args.dup
    browser_idx = pruned.index('--cookies-from-browser')
    file_idx = pruned.index('--cookies')

    [[browser_idx, 2], [file_idx, 2]]
      .select { |idx, _| idx }
      .sort_by { |idx, _| -idx }
      .each { |idx, len| pruned.slice!(idx, len) }

    pruned
  end

  def append_flags(args, flags)
    return args.dup if flags.empty?

    with_url_last(args) do |base_args, url|
      base_args + flags + [url]
    end
  end

  def with_url_last(args)
    reordered = args.dup
    url = reordered.pop
    yield(reordered, url)
  end

  def normalize_error(err)
    value = err.to_s
    return value if value.encoding == Encoding::UTF_8 && value.valid_encoding?

    candidate = value.dup
    if candidate.encoding == Encoding::ASCII_8BIT || candidate.encoding == Encoding::BINARY
      candidate.force_encoding(Encoding::UTF_8)
      return candidate if candidate.valid_encoding?

      return candidate.scrub('?')
    end

    candidate.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: '?')
  rescue Encoding::UndefinedConversionError, Encoding::InvalidByteSequenceError
    candidate.force_encoding(Encoding::UTF_8).scrub('?')
  end

  def tmp_dir
    dir = File.join('downloads', SecureRandom.hex(6))
    FileUtils.mkdir_p(dir)
    dir
  end

  def playlist?(url)
    url.include?('playlist?') || url.include?('&list=') || playlist_valid?(url)
  end

  def playlist_valid?(url)
    json, _err, ok = run_cmd(YTDLP, '-J', '--flat-playlist', url)
    ok&.success? && json.include?('"entries":')
  end

  def fetch_playlist_video_urls(url)
    json, _err, ok = run_cmd(YTDLP, '-J', '--flat-playlist', url)
    @playlist_total = 0
    @playlist_truncated = false
    @playlist_raw_total = 0
    return [] unless ok&.success?
    data = JSON.parse(json)
    entries = (data['entries'] || [])
    @playlist_raw_total = entries.size
    @playlist_truncated = @playlist_raw_total > MAX_PLAYLIST_ITEMS
    urls = entries
           .first(MAX_PLAYLIST_ITEMS)
           .map { |e| entry_to_url(e) }
           .compact
           .uniq
    @playlist_total = urls.size
    urls
  rescue => e
    @playlist_total = 0
    @playlist_truncated = false
    @playlist_raw_total = 0
    warn "Playlist parse error: #{e}"
    []
  end

  def entry_to_url(entry)
    return nil unless entry.is_a?(Hash)

    vid = entry['url'] || entry['id']
    return nil if vid.nil?
    vid = vid.to_s
    return nil if vid.strip.empty?

    vid.match?(/^https?:\/\//) ? vid : "https://www.youtube.com/watch?v=#{vid}"
  end

  def default_browser
    Process.uid.zero? ? nil : DEFAULT_BROWSER
  end

end
