FROM ruby:3.1-slim

ARG YTDLP_VERSION=2026.2.4

# Install system dependencies:
# - build tools
# - ffmpeg for audio processing
# - Node.js 20 (yt-dlp EJS runtime requires Node >= 20)
# - yt-dlp with default extras (includes EJS challenge scripts for pip installs)
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential libssl-dev ffmpeg python3-pip curl ca-certificates gnupg \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
      | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main" \
      > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends nodejs \
    && pip3 install --break-system-packages "yt-dlp[default]==${YTDLP_VERSION}" \
    && apt-get purge -y --auto-remove curl gnupg \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install gems
COPY Gemfile ./
RUN bundle install --without development test

# Copy application code
COPY . .

# Start the bot
CMD ["ruby", "bot.rb"]
