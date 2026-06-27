require_relative 'safe_text_helper'

module TelegramUtils
  MAX_RETRY_AFTER = (ENV['MAX_RETRY_AFTER'] || 10).to_i
  MAX_MESSAGE_CHARS = 4000
  DEFAULT_PROGRESS_INTERVAL_SECONDS = 3

  class ProgressNotifier
    def initialize(api, chat_id, min_interval: nil, clock: nil)
      @api = api
      @chat_id = chat_id
      @min_interval = min_interval || progress_interval_seconds
      @clock = clock || -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      @last_sent_at = nil
      @last_text = nil
    end

    def notify(text)
      return false if text.to_s.empty? || text == @last_text

      current_time = @clock.call
      return false if @last_sent_at && current_time - @last_sent_at < @min_interval

      sent = TelegramUtils.send_message_with_retry(
        @api,
        @chat_id,
        text,
        max_retries: 1,
        sleep_on_retry: true
      )
      if sent
        @last_sent_at = current_time
        @last_text = text
      end
      sent
    end

    private

    def progress_interval_seconds
      raw = ENV['TRANSCRIPTION_PROGRESS_INTERVAL_SECONDS'].to_s.strip
      value = raw.match?(/\A\d+(?:\.\d+)?\z/) ? raw.to_f : DEFAULT_PROGRESS_INTERVAL_SECONDS
      [value, 0.5].max
    end
  end

  def self.send_message_with_retry(api, chat_id, text, reply_markup: nil, max_retries: 1, sleep_on_retry: true)
    attempts = 0

    begin
      api.send_message(chat_id:, text:, reply_markup:)
      true
    rescue Telegram::Bot::Exceptions::ResponseError => e
      if e.error_code == 429
        retry_after = if e.respond_to?(:parameters)
          e.parameters&.[]('retry_after')
        else
          nil
        end
        retry_after = retry_after.to_i unless retry_after.nil?
        if retry_after && retry_after > 0 && retry_after <= MAX_RETRY_AFTER && attempts < max_retries && sleep_on_retry
          attempts += 1
          sleep retry_after
          retry
        end
      end
      warn "Telegram send_message failed (chat=#{chat_id}): #{e.class}: #{e.message}"
      false
    rescue => e
      warn "Telegram send_message failed (chat=#{chat_id}): #{e.class}: #{e.message}"
      false
    end
  end

  def self.send_long_text(api, chat_id, text, reply_markup: nil, max_chars: MAX_MESSAGE_CHARS, max_retries: 1, sleep_on_retry: true)
    chunks = split_text(text, max_chars:)
    return false if chunks.empty?

    chunks.each_with_index.all? do |chunk, index|
      send_message_with_retry(
        api,
        chat_id,
        chunk,
        reply_markup: index == chunks.length - 1 ? reply_markup : nil,
        max_retries:,
        sleep_on_retry:
      )
    end
  end

  def self.split_text(text, max_chars: MAX_MESSAGE_CHARS)
    value = SafeTextHelper.safe_text(text).strip
    return [] if value.empty?

    max_chars = max_chars.to_i
    raise ArgumentError, 'max_chars must be positive' unless max_chars.positive?

    chunks = []
    remaining = value
    while remaining.length > max_chars
      cut_at = remaining.rindex("\n", max_chars) || remaining.rindex(' ', max_chars) || max_chars
      cut_at = max_chars if cut_at <= 0

      chunk = remaining[0...cut_at].strip
      chunks << chunk unless chunk.empty?
      remaining = remaining[cut_at..].to_s.strip
    end

    chunks << remaining unless remaining.empty?
    chunks
  end
end
