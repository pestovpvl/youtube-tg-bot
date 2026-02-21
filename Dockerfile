FROM ruby:3.1-slim

ARG YTDLP_VERSION=2026.2.4

# Install system dependencies:
# - build tools
# - ffmpeg for audio processing
# - Node.js 20 (yt-dlp EJS runtime requires Node >= 20)
# - yt-dlp with default extras (includes EJS challenge scripts for pip installs)
RUN apt-get update \
    && apt-get install -y build-essential libssl-dev ffmpeg python3-pip curl ca-certificates gnupg \
    && curl -fsSL https://deb.nodesource.com/setup_20.x | bash - \
    && apt-get install -y nodejs \
    && pip3 install --break-system-packages "yt-dlp[default]==${YTDLP_VERSION}" \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install gems
COPY Gemfile ./
RUN bundle install --without development test

# Copy application code
COPY . .

# Start the bot
CMD ["ruby", "bot.rb"]
