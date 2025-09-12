FROM ruby:3.1-slim

# Install system dependencies: build tools, ffmpeg for audio processing, yt-dlp via pip
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential libssl-dev ffmpeg python3-pip curl wget \
    && pip3 install --break-system-packages yt-dlp \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install gems
COPY Gemfile ./
RUN bundle install --without development test

# Copy application code
COPY . .

# Start the bot
CMD ["ruby", "bot.rb"]
