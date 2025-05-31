#!/usr/bin/env python3
import os
import re
import subprocess
import tempfile
import uuid
import json
import logging

from dotenv import load_dotenv
from telegram import Update
from telegram.ext import (
    ApplicationBuilder,
    CommandHandler,
    MessageHandler,
    ContextTypes,
    filters,
)
import openai
import whisper

# Configure logging
logging.basicConfig(
    format="%(asctime)s - %(name)s - %(levelname)s - %(message)s",
    level=logging.INFO,
)
logger = logging.getLogger(__name__)

# Load environment variables from .env
load_dotenv()

TELEGRAM_TOKEN = os.getenv("TELEGRAM_TOKEN_YT_INSIGHT")
OPENAI_API_KEY_YT_INSIGHT = os.getenv("OPENAI_API_KEY_YT_INSIGHT")
WHISPER_MODEL = os.getenv("WHISPER_MODEL", "small")

if not TELEGRAM_TOKEN:
    logger.error("Environment variable TELEGRAM_TOKEN_YT_INSIGHT is not set")
    exit(1)
if not OPENAI_API_KEY_YT_INSIGHT:
    logger.error("Environment variable OPENAI_API_KEY_YT_INSIGHT is not set")
    exit(1)

# Configure OpenAI API key for summarization
openai.api_key = OPENAI_API_KEY_YT_INSIGHT

# Load local Whisper model for transcription
model = whisper.load_model(WHISPER_MODEL)


# Regex to detect YouTube URLs
YOUTUBE_REGEX = re.compile(
    r"(?:https?://)?(?:www\.)?(?:youtube\.com/watch\?v=|youtu\.be/)[A-Za-z0-9_-]+"
)

async def start(update: Update, context: ContextTypes.DEFAULT_TYPE):
    """Send a welcome message on /start"""
    await update.message.reply_text(
        "Привет! Отправь ссылку на YouTube-видео (до 30 минут), и я верну "
        "краткое резюме и ключевые пункты его аудио."
    )


async def handle_message(update: Update, context: ContextTypes.DEFAULT_TYPE):
    """Handle incoming messages: download, transcribe, summarize."""
    url = update.message.text.strip()
    if not YOUTUBE_REGEX.search(url):
        await update.message.reply_text(
            "Пожалуйста, отправьте корректную ссылку на YouTube-видео."
        )
        return

    status_msg = await update.message.reply_text("Скачиваю аудио...")
    try:
        with tempfile.TemporaryDirectory() as tmpdir:
            filename = f"{uuid.uuid4()}.mp3"
            filepath = os.path.join(tmpdir, filename)
            # Download audio using yt-dlp
            subprocess.run(
                [
                    "yt-dlp",
                    "--extract-audio",
                    "--audio-format",
                    "mp3",
                    "-o",
                    filepath,
                    url,
                ],
                check=True,
            )
            await status_msg.edit_text("Делаю транскрипцию аудио локально через Whisper...")
            # Transcribe audio locally with Whisper
            result = model.transcribe(filepath, language="ru")
            transcript = result.get("text", "")
    except subprocess.CalledProcessError:
        logger.exception("Error during audio download")
        await status_msg.edit_text("Ошибка при скачивании аудио.")
        return
    except Exception:
        logger.exception("Error during transcription")
        await status_msg.edit_text("Ошибка при транскрипции аудио.")
        return

    await status_msg.edit_text("Генерирую резюме и ключевые пункты...")
    try:
        messages = [
            {
                "role": "system",
                "content": "You are an assistant that summarizes Russian text.",
            },
            {
                "role": "user",
                "content": (
                    "Дай краткое резюме и выдели ключевые пункты следующего текста:\n\n"
                    f"{transcript}\n\n"
                    "Ответь в формате JSON с полями 'summary' и 'key_points' (массив строк)."
                ),
            },
        ]
        response = openai.ChatCompletion.create(
            model="gpt-4", messages=messages, temperature=0.3
        )
        content = response.choices[0].message.content
        data = json.loads(content)
        summary = data.get("summary", "").strip()
        key_points = data.get("key_points", [])
    except Exception:
        logger.exception("Error during summarization")
        await status_msg.edit_text(
            "Не удалось сформировать резюме. Вот что получилось:\n" + content
        )
        return

    # Send summary
    await status_msg.edit_text(f"📄 Резюме:\n{summary}")
    # Send key points
    points_text = "📌 Главные пункты:\n" + "\n".join(f"- {pt}" for pt in key_points)
    await update.message.reply_text(points_text)

def main():
    app = ApplicationBuilder().token(TELEGRAM_TOKEN).build()
    app.add_handler(CommandHandler("start", start))
    app.add_handler(
        MessageHandler(filters.TEXT & ~filters.COMMAND, handle_message)
    )
    # Start the bot (polling)
    app.run_polling()

if __name__ == "__main__":
    main()