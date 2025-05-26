FROM ruby:3.1-slim

# Install system dependencies: build tools, ffmpeg for audio processing, yt-dlp via pip
RUN apt-get update \
    && apt-get install -y build-essential libssl-dev ffmpeg python3-pip \
    # Allow pip to install in this environment (PEP 668)
    && pip3 install --break-system-packages yt-dlp \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install gems
COPY Gemfile ./
RUN bundle install

# Copy application code
COPY . .

# Expose the Sinatra port
EXPOSE 4567

# Default command: start the Sinatra app via Puma directly
CMD ["bundle", "exec", "puma", "-b", "tcp://0.0.0.0:4567"]