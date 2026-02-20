require 'securerandom'

class DownloadManager
  def initialize(max_concurrent:)
    @max_concurrent = max_concurrent
    @downloads = {}
    @mutex = Mutex.new
  end

  def reserve(chat_id, user_id)
    @mutex.synchronize do
      state = @downloads[chat_id]
      return [:active, state] if state
      return [:over_capacity, nil] if @downloads.size >= @max_concurrent

      job_id = SecureRandom.hex(6)
      @downloads[chat_id] = {
        job_id: job_id,
        cancel: false,
        has_stop_button: false,
        user_id: user_id
      }
      [:reserved, @downloads[chat_id]]
    end
  end

  def set_has_stop_button(chat_id, value)
    @mutex.synchronize do
      state = @downloads[chat_id]
      state[:has_stop_button] = value if state
    end
  end

  def cancel(chat_id, job_id, user_id)
    @mutex.synchronize do
      state = @downloads[chat_id]
      return :not_found unless state && state[:job_id] == job_id
      return :not_owner unless state[:user_id] == user_id

      state[:cancel] = true
      :canceled
    end
  end

  def canceled?(chat_id, job_id)
    @mutex.synchronize do
      state = @downloads[chat_id]
      state && state[:job_id] == job_id && state[:cancel]
    end
  end

  def finish(chat_id)
    @mutex.synchronize do
      @downloads.delete(chat_id)
    end
  end
end
