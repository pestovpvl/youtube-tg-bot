FROM ruby:3.1-slim

# Install runtime dependencies: ffmpeg for audio processing, yt-dlp via pip
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       ffmpeg python3-pip \
    && pip3 install --no-cache-dir yt-dlp \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install gems (cached via Gemfile.lock)
COPY Gemfile Gemfile.lock ./
RUN bundle install --jobs=4 --retry=3

# Copy application code
COPY . .

# Start the bot
CMD ["ruby", "poller.rb"]
