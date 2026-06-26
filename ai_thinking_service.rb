require 'digest'
require 'faraday'
require 'fileutils'
require 'json'
require 'securerandom'
require_relative 'safe_text_helper'

class AIThinkingService
  DEFAULT_TEXT_MODEL = 'gpt-4o-mini'
  DEFAULT_TTS_MODEL = 'gpt-4o-mini-tts'
  DEFAULT_TTS_VOICE = 'alloy'
  MAX_TTS_INPUT_CHARS = 12_000
  DEFAULT_MAX_CONTEXT_CHARS = 18_000
  MAX_REDUCTION_DEPTH = 3
  MIN_CONTEXT_CHARS = 1_000

  def initialize(
    api_key: ENV['OPENAI_API_KEY'],
    text_model: ENV['OPENAI_TEXT_MODEL'],
    tts_model: ENV['OPENAI_TTS_MODEL'],
    tts_voice: ENV['OPENAI_TTS_VOICE']
  )
    @api_key = api_key.to_s.strip
    @text_model = present_or_default(text_model, DEFAULT_TEXT_MODEL)
    @tts_model = present_or_default(tts_model, DEFAULT_TTS_MODEL)
    @tts_voice = present_or_default(tts_voice, DEFAULT_TTS_VOICE)
  end

  def configured?
    !@api_key.empty?
  end

  def summarize(material, lang:, outputs: [])
    analyze_material(
      material,
      lang: lang,
      outputs: outputs,
      instruction: 'Create a concise summary of the material.',
      format: summary_labels(lang)
    )
  end

  def thinking_card(material, lang:, outputs: [])
    analyze_material(
      material,
      lang: lang,
      outputs: outputs,
      instruction: 'Create a thinking card for the material.',
      format: thinking_card_labels(lang)
    )
  end

  def answer_question(material, question, lang:, outputs: [])
    question = safe_text(question)
    chat_completion(
      system_prompt(lang),
      <<~PROMPT,
        Answer the user's question only in the context of the current material.
        If the question is unrelated to the material, refuse with exactly this sentence:
        #{unrelated_question_text(lang)}

        Required answer format:
        #{custom_answer_labels(lang)}

        Material:
        #{material_context(material, outputs)[0, max_context_chars]}

        User question:
        #{question}
      PROMPT
      material
    )
  end

  def tts_input(text)
    safe_text(text).strip[0, MAX_TTS_INPUT_CHARS]
  end

  def speech_to_file(text, title: nil)
    raise 'OPENAI_API_KEY is not configured' unless configured?

    input = tts_input(text)
    raise 'No text is available for text-to-speech' if input.empty?

    response = connection.post('/v1/audio/speech') do |request|
      request.headers['Content-Type'] = 'application/json'
      request.body = JSON.generate(
        model: @tts_model,
        voice: @tts_voice,
        input: input,
        response_format: 'mp3'
      )
    end

    unless response.success?
      raise "OpenAI TTS failed: #{response.status} #{safe_text(response.body)[0, 500]}"
    end

    dir = File.join('downloads', 'tts')
    FileUtils.mkdir_p(dir)
    basename = safe_filename(title || 'audio')
    path = File.join(dir, "#{basename}-#{SecureRandom.hex(4)}.mp3")
    File.binwrite(path, response.body)
    path
  end

  private

  def analyze_material(material, lang:, outputs:, instruction:, format:)
    context = material_context(material, outputs)
    if context.length <= max_context_chars
      return chat_completion(
        system_prompt(lang),
        action_prompt(instruction, format, context),
        material
      )
    end

    notes = context_chunks(context).each_with_index.map do |chunk, index|
      chat_completion(
        system_prompt(lang),
        <<~PROMPT,
          Extract accurate, concise notes from part #{index + 1} of the material.
          Preserve facts, arguments, conclusions, and practical recommendations needed for the final analysis.
          Do not create the final answer yet.

          Material part:
          #{chunk}
        PROMPT
        material
      )
    end

    reduced_notes = reduce_notes(notes, material, lang)
    chat_completion(
      system_prompt(lang),
      action_prompt(instruction, format, reduced_notes),
      material
    )
  end

  def action_prompt(instruction, format, context)
    instruction = safe_text(instruction)
    format = safe_text(format)
    context = safe_text(context)

    <<~PROMPT
      #{instruction}

      Required format:
      #{format}

      Material:
      #{context}
    PROMPT
  end

  def context_chunks(text)
    text.scan(/.{1,#{analysis_chunk_chars}}/m).map(&:strip).reject(&:empty?)
  end

  def reduce_notes(notes, material, lang, depth: 0)
    combined = notes.each_with_index.map { |note, index| "Part #{index + 1}:\n#{note}" }.join("\n\n")
    return combined if combined.length <= max_context_chars
    return combined[0, max_context_chars] if depth >= MAX_REDUCTION_DEPTH

    reduced = context_chunks(combined).map do |chunk|
      chat_completion(
        system_prompt(lang),
        <<~PROMPT,
          Merge these intermediate notes into a shorter factual set of notes.
          Preserve distinct ideas, conclusions, and recommendations. Do not create the final answer.

          Notes:
          #{chunk}
        PROMPT
        material
      )
    end
    reduced_combined = reduced.each_with_index.map { |note, index| "Part #{index + 1}:\n#{note}" }.join("\n\n")
    return reduced_combined[0, max_context_chars] if reduced_combined.length >= combined.length
    return reduced.first.to_s[0, max_context_chars] if reduced.length == 1

    reduce_notes(reduced, material, lang, depth: depth + 1)
  end

  def chat_completion(system, user, material)
    raise 'OPENAI_API_KEY is not configured' unless configured?

    response = connection.post('/v1/chat/completions') do |request|
      request.headers['Content-Type'] = 'application/json'
      request.body = JSON.generate(
        model: @text_model,
        temperature: 0.2,
        user: safety_identifier(material),
        messages: [
          { role: 'system', content: system },
          { role: 'user', content: user }
        ]
      )
    end

    unless response.success?
      raise "OpenAI request failed: #{response.status} #{response.body.to_s[0, 500]}"
    end

    body = JSON.parse(response.body)
    body.dig('choices', 0, 'message', 'content').to_s.strip
  end

  def connection
    @connection ||= Faraday.new(url: 'https://api.openai.com') do |faraday|
      faraday.request :authorization, 'Bearer', @api_key
      faraday.options.timeout = env_integer('OPENAI_TIMEOUT', 120, min: 1)
      faraday.options.open_timeout = env_integer('OPENAI_OPEN_TIMEOUT', 20, min: 1)
    end
  end

  def system_prompt(lang)
    if lang == 'ru'
      'Ты помогаешь осмысливать конкретный материал. Отвечай по-русски, кратко, структурно и только на основании текста. Если данных недостаточно, прямо скажи об этом. Не выдумывай факты.'
    else
      'You help reason about a specific material. Answer in English, briefly, structurally, and only from the provided text. If there is not enough information, say so directly. Do not invent facts.'
    end
  end

  def material_context(material, outputs)
    parts = []
    append_context_field(parts, 'Title', material['title'])
    append_context_field(parts, 'Source type', material['source_type'], required: true)
    append_context_field(parts, 'Source URL', material['source_url'])
    append_context_field(parts, 'Original text', material['original_text'], multiline: true)
    append_context_field(parts, 'Cleaned text', material['cleaned_text'], multiline: true)
    append_context_field(parts, 'Transcript', material['transcript'], multiline: true)

    outputs.each do |output|
      next unless output

      content = safe_text(output['content_text'])
      next if content.strip.empty?

      parts << "#{safe_text(output['output_type'])}:\n#{content}"
    end

    context = parts.join("\n\n")
    context.empty? ? '[No text content is available for this material.]' : context
  end

  def append_context_field(parts, label, value, multiline: false, required: false)
    text = safe_text(value)
    return if !required && text.strip.empty?

    separator = multiline ? ":\n" : ': '
    parts << "#{label}#{separator}#{text}"
  end

  def summary_labels(lang)
    if lang == 'ru'
      "- Главная мысль\n- Ключевые идеи\n- Что важно запомнить\n- Практическая польза"
    else
      "- Main idea\n- Key points\n- What to remember\n- Practical value"
    end
  end

  def thinking_card_labels(lang)
    if lang == 'ru'
      "- Главная мысль\n- Почему это важно\n- Оценка пользы: 0-10\n- Почему такая оценка\n- 3 вопроса для размышления\n- Главный вопрос\n- Что мне стоит проговорить"
    else
      "- Main idea\n- Why it matters\n- Usefulness score: 0-10\n- Why this score\n- 3 reflection questions\n- Main question\n- What I should say out loud"
    end
  end

  def custom_answer_labels(lang)
    if lang == 'ru'
      "- Короткий прямой ответ\n- Объяснение на основе материала\n- Практический вывод\n- Уточняющий вопрос"
    else
      "- Short direct answer\n- Explanation based on the material\n- Practical takeaway\n- Clarifying question"
    end
  end

  def unrelated_question_text(lang)
    if lang == 'ru'
      'Этот режим отвечает только по текущему материалу. Задай вопрос, связанный с этим видео, аудио или текстом.'
    else
      'This mode only answers questions about the current material. Please ask something related to this video, audio, or text.'
    end
  end

  def safety_identifier(material)
    raw = material['telegram_user_id'] || material[:telegram_user_id] || 'unknown'
    Digest::SHA256.hexdigest("telegram:#{raw}")
  end

  def safe_filename(value)
    normalized = safe_text(value).gsub(/[^0-9A-Za-z._-]+/, '-').gsub(/\A-+|-+\z/, '')
    normalized.empty? ? 'audio' : normalized[0, 80]
  end

  def present?(value)
    !value.nil? && !safe_text(value).strip.empty?
  end

  def present_or_default(value, default)
    text = safe_text(value).strip
    text.empty? ? default : text
  end

  def safe_text(value)
    SafeTextHelper.safe_text(value)
  end

  def max_context_chars
    raw = ENV['AI_MAX_CONTEXT_CHARS'].to_s.strip
    value = raw.match?(/\A\d+\z/) ? raw.to_i : DEFAULT_MAX_CONTEXT_CHARS
    [value, MIN_CONTEXT_CHARS].max
  end

  def analysis_chunk_chars
    raw = ENV['AI_ANALYSIS_CHUNK_CHARS'].to_s.strip
    value = raw.match?(/\A\d+\z/) ? raw.to_i : [max_context_chars - 2_000, 1_000].max
    [[value, 1_000].max, max_context_chars - 500].min
  end

  def env_integer(name, default, min:)
    raw = ENV[name].to_s.strip
    value = raw.match?(/\A\d+\z/) ? raw.to_i : default
    [value, min].max
  end
end
