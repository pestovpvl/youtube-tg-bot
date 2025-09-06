# Telegram YouTube MP3 Bot

A simple Telegram bot that takes a YouTube video or playlist link and returns MP3 audio files.

## Features
- Supports single YouTube videos and playlists.
- Converts audio using `yt-dlp`.
- Sends MP3 files directly via Telegram.
- Cleans up temporary files after sending.
- Multi-language responses (English and Russian, auto-detected from Telegram `language_code`).

## Requirements
- Ruby 3.x
- [yt-dlp](https://github.com/yt-dlp/yt-dlp) installed and available in `$PATH`
- Telegram Bot API token

## Setup
1. Clone the repo:
   ```bash
   git clone https://github.com/yourname/telegram-youtube-mp3-bot.git
   cd telegram-youtube-mp3-bot

2. Install gems:
    ```bundle install```

3. Create a .env file:
    ```cp .env.example .env```
# edit with your TELEGRAM_TOKEN and optional TG_PROXY

4. Run the bot:
    ```ruby bot.rb```

## Environment Variables

TELEGRAM_TOKEN – your Telegram bot token (required).

MAX_PLAYLIST_ITEMS – limit playlist items to avoid spamming (default: 20).

TG_PROXY – optional proxy string (e.g., socks5).

## License

MIT