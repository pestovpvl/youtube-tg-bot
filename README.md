![Ruby](https://img.shields.io/badge/ruby-3.3-red.svg)
![RSpec](https://img.shields.io/badge/tests-209-brightgreen.svg)
![Coverage](https://img.shields.io/badge/coverage-95%25-brightgreen.svg)
![License](https://img.shields.io/badge/license-MIT-blue.svg)

# AI Media Assistant

A Telegram bot that turns videos, voice notes and text into something you can use: transcripts, summaries, "thinking cards", spoken audio and answers to your questions. Built in Ruby with OpenAI speech-to-text, text and text-to-speech models.

Send it a YouTube, VK or RuTube link, a voice message, an audio or video file, or a piece of text. The bot saves it as a material and offers one-tap AI actions.

More about the project: [pavelpestov.com/projects/ai-media-assistant](https://pavelpestov.com/projects/ai-media-assistant/)

## Features

- **Transcripts of any length.** The bot uses existing subtitles when available. Otherwise it downloads the audio, removes silence, compresses it, splits it into parts that fit the model's limits and transcribes them with `gpt-4o-transcribe`.
- **Summaries and thinking cards.** Long transcripts are analysed chunk by chunk and merged into one result instead of being cut off.
- **Questions about the material.** `/ask` answers questions about the last saved material.
- **Make audio.** It turns any text material into an MP3 with OpenAI TTS.
- **Video to MP3.** It converts single videos and playlists, for everyone.
- **Two languages.** English and Russian, detected from Telegram or set with `/language en|ru`.
- **Access control.** AI features are limited to an allowlist of Telegram user IDs, with a cap on concurrent AI jobs per process and one per chat.
- **Reliability.** SQLite job history, claimable transcription jobs that recover after a crash, Telegram 429 handling and cleanup of temporary files.

## How it works

```
link / voice / file / text
        │
        ▼
  save material (SQLite)
        │
        ▼
subtitles (yt-dlp) ──none──▶ ffmpeg: compress, remove silence, split ──▶ gpt-4o-transcribe
        │                                                                     │
        └──────────────────────────── transcript ◀────────────────────────────┘
                                          │
                         chunked analysis (gpt-4o-mini)
                                          │
        Transcript · Summary · Thinking card · Make audio · Ask a question
```

Transcripts and generated results are stored and reused when a button is pressed again.

## Stack

Ruby · telegram-bot-ruby · OpenAI API (gpt-4o-transcribe, gpt-4o-mini, gpt-4o-mini-tts) · yt-dlp · ffmpeg · SQLite · RSpec · SimpleCov · Docker

## Requirements

- Ruby 3.3
- [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [ffmpeg](https://ffmpeg.org/) available in `$PATH`
- A Telegram bot token
- An OpenAI API key for the AI features

## Setup

```bash
git clone https://github.com/pestovpvl/youtube-tg-bot.git
cd youtube-tg-bot
bundle install
cp .env.example .env   # set TELEGRAM_TOKEN, OPENAI_API_KEY, ALLOWED_AI_USER_IDS
ruby bot.rb
```

Or with Docker: `docker compose up -d`.

## Tests

```bash
bundle exec rspec
```

The tests that check playlist detection call `yt-dlp`, so it needs to be installed.

## Configuration

<details>
<summary>All environment variables</summary>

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

</details>

## Materials and AI actions

The bot stores processed materials in SQLite:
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
