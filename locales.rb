# locales.rb

LOCALES = {
  'en' => {
    start:    "Send me a YouTube video/playlist link, I'll return MP3.",
    received: "Got the link. Preparing MP3… This may take a while.",
    failed:   "Could not fetch items. Please check the link.",
    processing: ->(idx, total, url) { "Processing #{idx}/#{total}: #{url}" },
    done:     "Done ✅"
  },
  'ru' => {
    start:    "Пришли ссылку на видео или плейлист YouTube, я верну MP3.",
    received: "Принял ссылку. Готовлю MP3… Это может занять время.",
    failed:   "Не удалось получить элементы. Проверь ссылку.",
    processing: ->(idx, total, url) { "Обработка #{idx}/#{total}: #{url}" },
    done:     "Готово ✅"
  }
}

def t(message, key, *args)
  lang = message.from&.language_code || 'en'
  dict = LOCALES[lang] || LOCALES['en']
  value = dict[key]
  value.is_a?(Proc) ? value.call(*args) : value
end
