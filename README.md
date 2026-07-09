![Ruby](https://img.shields.io/badge/ruby-3.3.5-red.svg)
![RSpec](https://img.shields.io/badge/tests-34%20passing-brightgreen.svg)
![Coverage](https://img.shields.io/badge/coverage-88.16%25-green.svg)
![License](https://img.shields.io/badge/license-MIT-blue.svg)

# Telegram Video MP3 Bot

A simple Telegram bot that takes a YouTube, VK, or RuTube video or playlist link and returns MP3 audio files.

## Features
- Supports single YouTube, VK, and RuTube videos and playlists.
- Converts audio using `yt-dlp`.
- Sends MP3 files directly via Telegram.
- Cleans up temporary files after sending.
- Multi-language responses (English and Russian, auto-detected from Telegram `language_code`).
- Stores text/link/uploaded media materials and offers AI actions: summary, thinking card, and allowlisted `/ask` questions about the last material.

## Requirements
- Ruby 3.x
- [yt-dlp](https://github.com/yt-dlp/yt-dlp) installed and available in `$PATH`
- [ffmpeg](https://ffmpeg.org/) installed and available in `$PATH` for audio conversion, splitting, silence removal, and transcription preprocessing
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

LOG_INCOMING_MESSAGES – set to `1` to log incoming Telegram message chat/user IDs and message type for polling diagnostics (default: `0`).

MAX_PLAYLIST_ITEMS – limit playlist items to avoid spamming (default: 50). If you previously relied on the old 1000 default, set this explicitly in your environment.

TG_PROXY – optional proxy string (e.g., socks5).

YTDLP_BROWSER – browser profile to pull cookies from (default: `chrome` for non-root users). Set to `none` (or leave empty) to disable browser cookies; root users must set it explicitly if they want to use cookies.

PROGRESS_EVERY – send progress messages every N tracks for playlists (default: 5).

MAX_RETRY_AFTER – max retry delay (seconds) for Telegram 429 responses before skipping the message (default: 10).

TELEGRAM_CONNECTION_TIMEOUT – Telegram API request timeout in seconds (default: 60).

TELEGRAM_CONNECTION_OPEN_TIMEOUT – Telegram API connection open timeout in seconds (default: 30).

DATABASE_URL – optional SQLite file path for download history and diagnostics (default: `db/downloads.sqlite3`).

OPENAI_API_KEY – optional OpenAI API key. Required for AI summary, thinking card, `/ask`, text-to-audio, and transcription fallback.

OPENAI_TEXT_MODEL – OpenAI model for text reasoning responses (default: `gpt-4o-mini`).

OPENAI_TTS_MODEL – OpenAI model for text-to-speech responses (default: `gpt-4o-mini-tts`).

OPENAI_TTS_VOICE – OpenAI voice for text-to-speech responses (default: `alloy`).

OPENAI_TRANSCRIBE_MODEL – OpenAI model for speech-to-text fallback when YouTube subtitles are unavailable (default: `gpt-4o-transcribe`).

ALLOWED_AI_USER_IDS – comma-separated Telegram user IDs allowed to use all AI/content features: text materials, AI buttons, `/ask`, and `/question`.

TELEGRAM_FILE_DOWNLOAD_TIMEOUT – Telegram file download read timeout in seconds for uploaded voice/audio/video/document materials (default: `120`).

TELEGRAM_FILE_DOWNLOAD_OPEN_TIMEOUT – Telegram file download connection open timeout in seconds for uploaded media (default: `20`).

AI_MAX_CONTEXT_CHARS – max material context sent to the text model (default: `18000`).

AI_ANALYSIS_CHUNK_CHARS – chunk size used to analyze long transcripts before final synthesis (default: `16000`).

YTDLP_TRANSCRIPT_LANGS – subtitle languages to try for supported site transcripts before summary/thinking actions (default: `ru,en.*`).

TRANSCRIPTION_AUDIO_BITRATE – bitrate for compressed audio before OpenAI transcription (default: `64k`).

TRANSCRIPTION_SEGMENT_SECONDS – segment length for transcription chunks (default: `600`). If this is higher than `TRANSCRIPTION_MAX_SEGMENT_DURATION_SECONDS`, the lower max-duration value is used.

TRANSCRIPTION_MAX_SEGMENT_DURATION_SECONDS – max duration per transcription upload, kept below OpenAI's model duration limit by default (default: `1320`).

TRANSCRIPTION_MAX_UPLOAD_BYTES – max bytes per transcription upload, kept below OpenAI's 25 MB file limit by default (default: `25165824`, 24 MiB).

TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS – time after which an interrupted transcription claim can be reclaimed (default: `3600`, minimum: `60`).

TRANSCRIPTION_PROGRESS_INTERVAL_SECONDS – minimum delay between Telegram transcription progress messages (default: `3`, minimum: `0.5`).

MAX_CONCURRENT_AI_JOBS – max concurrent AI/content jobs across the process (default: `2`). The bot also allows only one active AI job per chat.

## Content Thinking

The bot now stores processed materials in SQLite:
- YouTube links are saved after a request is accepted.
- YouTube transcription is lazy: it starts only when an allowed user presses `Transcript`, `Transcript .txt`, `Summary`, `Thinking card`, or `Make audio`.
- The bot first tries manual or automatic YouTube subtitles. If they are unavailable, it downloads temporary audio, compresses it, removes silence, splits oversized audio into parts, transcribes every part, and stores the combined transcript.
- A stored transcript and generated summary/thinking card are reused on repeated button presses.
- Long transcripts are analyzed in chunks and reduced into a final result instead of being truncated.
- Uploaded Telegram voice, audio, video, and audio/video document messages from allowlisted users are downloaded, transcribed with OpenAI, saved as materials, and then get the same AI action buttons.
- Plain text and forwarded text are saved as materials.
- User language can be set with `/language en` or `/language ru`.

After a material is saved, the bot shows buttons:
- `Make audio` / `Сделать аудио`
- `Transcript` / `Транскрипт`
- `Transcript .txt` / `Транскрипт .txt`
- `Summary` / `Саммари`
- `Thinking card` / `Карточка мышления`
- `Ask a question` / `Задать вопрос`
- `Save` / `Сохранить`

AI/content features are intentionally restricted. A user must be listed in `ALLOWED_AI_USER_IDS` to save text materials, receive AI buttons after YouTube downloads, generate summaries/cards/audio, or use `/ask`. Existing YouTube-to-MP3 conversion remains available to everyone.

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

Content materials are stored separately in the same SQLite database when content-thinking features are used. Text materials keep the submitted text so summary, thinking-card, and `/ask` actions can reuse it.

## Manual AI Test Scenarios

- Set `OPENAI_API_KEY` and `ALLOWED_AI_USER_IDS` in `.env`.
- Send `/language ru`, then send Russian text. Verify Russian buttons and AI responses.
- Send `/language en`, then send English text. Verify English buttons and AI responses.
- Click `Summary` for a text material.
- Click `Thinking card` for a text material.
- Click `Make audio` for a text material and confirm an MP3 is returned.
- Click `Transcript` for a saved YouTube/audio/video material and confirm the transcript is returned in Telegram-sized chunks.
- Click `Transcript .txt` for a saved YouTube/audio/video material and confirm the full transcript is returned as one text file.
- Send a Telegram video file as an allowed user and confirm the bot transcribes it and returns AI buttons.
- Send `/ask Why is this important?` from an allowed Telegram user after a material was saved.
- Send `/ask ...` from a non-allowed user and confirm the bot refuses.
- Send a YouTube link and confirm the existing MP3 conversion still works and the AI buttons appear after completion.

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
