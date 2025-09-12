require 'open3'
require 'json'
require 'securerandom'
require 'fileutils'

class YouTubeDownloader
  def initialize(bot, chat_id)
    @bot = bot
    @chat_id = chat_id
  end
  MAX_PLAYLIST_ITEMS = (ENV['MAX_PLAYLIST_ITEMS'] || 1000).to_i
  YTDLP = 'yt-dlp'
  COMMON_FLAGS = [
    '--ignore-errors',
    '--no-progress',
    '--extract-audio',
    '--audio-format', 'mp3',
    '--audio-quality', '0',
    '--extractor-args', 'youtube:player_client=android'
  ]

  def urls_from(url)
    playlist?(url) ? fetch_playlist_video_urls(url) : [url]
  end

  def download_mp3(url)
    dir = tmp_dir
    template = File.join(dir, '%(title)s.%(ext)s')
    args = COMMON_FLAGS + ['-o', template, '--no-playlist', url]
    _out, err, ok = run_cmd(YTDLP, *args)
    if !err.empty? || err.nil?
      @bot.api.send_message(chat_id: @chat_id, text: err)
      return
    end
    warn "yt-dlp failed: #{err}" unless ok
    Dir.glob(File.join(dir, '*.mp3'))
  end

  private

  def run_cmd(*cmd)
    Open3.capture3(*cmd)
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
    ok && json.include?('"entries":')
  end

  def fetch_playlist_video_urls(url)
    json, err, ok = run_cmd(YTDLP, '-J', '--flat-playlist', url)
    return [] unless ok
    data = JSON.parse(json)
    (data['entries'] || []).first(MAX_PLAYLIST_ITEMS).map { |e| entry_to_url(e) }
  rescue => e
    warn "Playlist parse error: #{e}"
    []
  end

  def entry_to_url(entry)
    vid = entry['url'] || entry['id']
    vid&.match?(/^https?:\/\//) ? vid : "https://www.youtube.com/watch?v=#{vid}"
  end
end
