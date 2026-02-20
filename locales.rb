# locales.rb

def ru_parts_word(n)
  n = n.to_i.abs
  last_two = n % 100
  last = n % 10

  return 'часть' if last == 1 && last_two != 11
  return 'части' if (2..4).include?(last) && !(12..14).include?(last_two)

  'частей'
end

LOCALES = {
  'en' => {
    start:         "Send me a YouTube video/playlist link, I'll return MP3.",
    files_uploads_issue: "Got the problem while uploads files",
    received:      "Got the link. Preparing MP3… This may take a while.",
    failed:        "Could not fetch items. Please check the link.",
    processing:    ->(idx, total, url) { "Processing #{idx}/#{total}: #{url}" },
    progress:       "Progress:",
    done:          "Done ✅",
    long_video_message: "🤔 It seems this video is quite long...",
    lets_convert_message: "💡 I’ll make the audio lower quality so that Telegram allows me to send it to you!",
    splitting_audio:       ->(parts) { "The audio is huge. I’ll split it into #{parts} parts (starting from the end) and send them one by one." },
    share:         "🎉 Share this bot with your friends so they can also download audio from YouTube!",
    share_button:  "Share the bot",
    shared_text: "🚀 A fast bot to convert YouTube videos into MP3. 🎧 Just send a link and get audio directly in chat!",
    share_action_text: "Share the bot link with your friends ⬇️ ⬇️ ⬇️",
    send_failed: "Send failed:",
    text_share_btn: "Share the bot ↗️",
    stop_button: "Stop download",
    stop_ready: "Playlist download started. You can stop it with the button below.",
    stopping: "Stopping… I will finish the current track and halt the playlist.",
    stopped: "Playlist download stopped.",
    already_downloading: "A download is already running. Use the Stop button to cancel it.",
    download_in_progress: "A download is already in progress. Please wait for it to finish before starting another.",
    stop_not_found: "Download already completed or not found.",
    playlist_limited: ->(limit, total) { "Playlist has #{total} items. I will download only the first #{limit}." },
    server_busy: ->(limit) { "Server is busy. Please try again later (max #{limit} downloads at once)." },
    download_failed: "Sorry, something went wrong while processing your download. Please try again later."
  },
  'ru' => {
    start:         "Пришли ссылку на видео или плейлист YouTube, я верну MP3.",
    files_uploads_issue: "Получил ошибку при попытке загрузки файла",
    received:      "Принял ссылку. Готовлю MP3… Это может занять время.",
    failed:        "Не удалось получить элементы. Проверь ссылку.",
    processing:    ->(idx, total, url) { "Обработка #{idx}/#{total}: #{url}" },
    progress: "Прогресс:",
    done:          "Готово ✅",
    long_video_message: "🤔 Кажется, это видео довольно длинное...",
    lets_convert_message: "💡 Я сделаю звук более низкого качества, чтобы Телеграм разрешил отправить его тебе!",
    splitting_audio:       ->(parts) { "Аудио слишком большое. Разделю его на #{parts} #{ru_parts_word(parts)} (буду отправлять с конца) и отправлю по очереди." },
    share:         "🎉 Поделитесь этим ботом с друзьями, чтобы они тоже могли скачивать аудио с YouTube!",
    share_button:  "Поделиться ботом",
    shared_text: "🚀 Удобный бот для конвертации видео с YouTube в MP3. 🎧 Отправь ссылку — и получи аудио прямо в чат!",
    share_action_text: "Поделись ссылкой на бота с друзьями ⬇️ ⬇️ ⬇️",
    send_failed: "Ошибка отправки:",
    text_share_btn: "Поделиться ботом ↗️",
    stop_button: "Остановить загрузку",
    stop_ready: "Загрузка плейлиста началась. Можно остановить кнопкой ниже.",
    stopping: "Останавливаю… Завершу текущий трек и остановлю плейлист.",
    stopped: "Загрузка плейлиста остановлена.",
    already_downloading: "Сейчас уже идет загрузка. Нажмите кнопку «Остановить загрузку», чтобы отменить.",
    download_in_progress: "Сейчас идет загрузка. Дождитесь завершения, прежде чем начинать новую.",
    stop_not_found: "Загрузка уже завершена или не найдена.",
    playlist_limited: ->(limit, total) { "В плейлисте #{total} видео. Скачаю только первые #{limit}." },
    server_busy: ->(limit) { "Сервер занят. Попробуйте позже (одновременно максимум #{limit} загрузок)." },
    download_failed: "Произошла ошибка при обработке загрузки. Попробуйте позже."
  }
}

def t(message, key, *args)
  lang = message.from&.language_code || 'en'
  dict = LOCALES[lang] || LOCALES['en']
  value = dict[key]
  value.is_a?(Proc) ? value.call(*args) : value
end
