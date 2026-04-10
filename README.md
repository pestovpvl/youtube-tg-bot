![Ruby](https://img.shields.io/badge/ruby-3.3.5-red.svg)
![RSpec](https://img.shields.io/badge/tests-34%20passing-brightgreen.svg)
![Coverage](https://img.shields.io/badge/coverage-88.16%25-green.svg)
![License](https://img.shields.io/badge/license-MIT-blue.svg)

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

MAX_PLAYLIST_ITEMS – limit playlist items to avoid spamming (default: 50). If you previously relied on the old 1000 default, set this explicitly in your environment.

TG_PROXY – optional proxy string (e.g., socks5).

YTDLP_BROWSER – browser profile to pull cookies from (default: `chrome` for non-root users). Set to `none` (or leave empty) to disable browser cookies; root users must set it explicitly if they want to use cookies.

PROGRESS_EVERY – send progress messages every N tracks for playlists (default: 5).

MAX_RETRY_AFTER – max retry delay (seconds) for Telegram 429 responses before skipping the message (default: 10).

TELEGRAM_CONNECTION_TIMEOUT – Telegram API request timeout in seconds (default: 60).

TELEGRAM_CONNECTION_OPEN_TIMEOUT – Telegram API connection open timeout in seconds (default: 30).

DATABASE_URL – optional SQLite file path for download history and diagnostics (default: `db/downloads.sqlite3`).

## Download History

The bot stores lightweight download diagnostics in SQLite. It records:
- `job_id`
- `chat_id`
- `user_id`
- sanitized source URL (first URL-like substring from the message, with fragments and non-essential query params removed)
- status transitions: `received`, `processing`, `done`, `failed`, `canceled`
- error message for failed jobs
- timestamps for creation, start, finish, and last update

The bot does not persist the full raw Telegram message body.

To inspect recent records:
```bash
make downloads-history
make downloads-history LIMIT=50
make downloads-history STATUS=processing
make downloads-failures
```

If the bot runs in Docker, execute the same commands inside the container:
```bash
docker compose exec poller make downloads-history
docker compose exec poller make downloads-failures
docker compose exec poller env STATUS=processing bundle exec ruby ./scripts/downloads_history.rb
docker compose exec poller env LIMIT=50 bundle exec ruby ./scripts/downloads_history.rb
```

## Troubleshooting

- If yt-dlp reports `No supported JavaScript runtime could be found`, install Node.js 20+ in your runtime/container and retry. For pip installs, use `yt-dlp[default]` so EJS challenge scripts are available. You can verify with:
  `node -v && yt-dlp --version`
- Docker image installs pre-release `yt-dlp` builds by default for faster YouTube extractor fixes. To pin/override package spec, use:
  `docker build --build-arg YTDLP_PACKAGE='yt-dlp[default]==YYYY.M.D' .`
- If yt-dlp reports `HTTP Error 403: Forbidden`, make sure you are logged into YouTube in the browser whose cookies are used (`chrome` by default). The bot will automatically retry the download with alternate player clients, but a valid session may still be required for age- or region-gated videos.
- If yt-dlp says that only image formats are available, the video is likely blocked for your account or region. Try downloading it manually with `yt-dlp` first to ensure your browser cookies are valid.
- To quickly validate current cookies inside Docker, run `make refresh-check`.
- To automate checks via cron (hourly by default, customizable via `CRON_SCHEDULE`) with log output, run `make refresh-check-cron` and inspect with `make refresh-check-cron-show`.

## License

MIT
