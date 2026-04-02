FROM ruby:3.3.5-slim

ARG YTDLP_PACKAGE=yt-dlp[default]

# Install system dependencies:
# - build tools
# - ffmpeg for audio processing
# - Node.js 20 (yt-dlp EJS runtime requires Node >= 20)
# - yt-dlp with default extras (installed into runtime venv)
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential libssl-dev libsqlite3-dev ffmpeg python3 python3-venv curl ca-certificates gnupg \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
      | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main" \
      > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends nodejs \
    && python3 -m venv /opt/yt-dlp \
    && /opt/yt-dlp/bin/pip install --pre --no-cache-dir "${YTDLP_PACKAGE}" \
    && ln -sf /opt/yt-dlp/bin/yt-dlp /usr/local/bin/yt-dlp \
    && node -e "const major = Number(process.versions.node.split('.')[0]); if (major < 20) { console.error('Error: Node.js 20 or newer is required, but detected ' + process.versions.node); process.exit(1); }" \
    && yt-dlp --version >/dev/null \
    && apt-get purge -y --auto-remove curl gnupg \
    && rm -f /etc/apt/sources.list.d/nodesource.list /etc/apt/keyrings/nodesource.gpg \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install gems
COPY Gemfile Gemfile.lock ./
RUN bundle config set --local without 'development test' \
    && bundle install

# Copy application code
COPY . .

# Start the bot
CMD ["bundle", "exec", "ruby", "bot.rb"]
