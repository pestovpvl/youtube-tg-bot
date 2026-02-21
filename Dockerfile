FROM ruby:3.1-slim

ARG YTDLP_VERSION=2026.01.15

# Install system dependencies:
# - build tools
# - ffmpeg for audio processing
# - nodejs for yt-dlp JavaScript runtime (required by YouTube extractor)
# - yt-dlp via pip
RUN apt-get update \
    && apt-get install -y build-essential libssl-dev ffmpeg python3-pip nodejs \
    && pip3 install --break-system-packages "yt-dlp==${YTDLP_VERSION}" \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install gems
COPY Gemfile ./
RUN bundle install --without development test

# Copy application code
COPY . .

# Start the bot
CMD ["ruby", "bot.rb"]
