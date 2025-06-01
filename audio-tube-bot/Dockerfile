FROM python:3.10-slim

# Install ffmpeg for audio processing
RUN apt-get update \
    && apt-get install -y ffmpeg \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install Python dependencies
COPY requirements.txt ./
# Install Python dependencies
RUN pip install --no-cache-dir -r requirements.txt

# Pre-download Whisper 'tiny' model to cache at build time (avoids runtime download)
RUN python3 - <<EOF
import whisper
whisper.load_model("tiny")
EOF

# Copy application code
COPY . .

# Default command: start the YouTube insight bot
CMD ["python", "yt_insight_bot.py"]