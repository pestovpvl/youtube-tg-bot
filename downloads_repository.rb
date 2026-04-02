require 'sqlite3'
require 'time'

class DownloadsRepository
  DEFAULT_DB_PATH = ENV.fetch('DATABASE_URL', 'db/downloads.sqlite3')

  def initialize(db_path: DEFAULT_DB_PATH)
    @db_path = db_path
    ensure_directory!
    @db = SQLite3::Database.new(@db_path)
    @db.results_as_hash = true
    ensure_schema!
  end

  def create(job_id:, chat_id:, user_id:, source_url:, status:)
    timestamp = now
    execute(
      <<~SQL,
        INSERT INTO downloads (
          job_id, chat_id, user_id, source_url, status,
          error_message, created_at, updated_at, started_at, finished_at
        ) VALUES (?, ?, ?, ?, ?, NULL, ?, ?, NULL, NULL)
      SQL
      [job_id, chat_id, user_id, source_url, status, timestamp, timestamp]
    )
  rescue SQLite3::Exception => e
    warn "DownloadsRepository#create failed: #{e.class}: #{e.message}"
  end

  def mark_processing(job_id)
    timestamp = now
    execute(
      <<~SQL,
        UPDATE downloads
        SET status = ?, started_at = COALESCE(started_at, ?), updated_at = ?, error_message = NULL
        WHERE job_id = ?
      SQL
      ['processing', timestamp, timestamp, job_id]
    )
  rescue SQLite3::Exception => e
    warn "DownloadsRepository#mark_processing failed: #{e.class}: #{e.message}"
  end

  def mark_done(job_id)
    finish_with_status(job_id, 'done')
  end

  def mark_canceled(job_id)
    finish_with_status(job_id, 'canceled')
  end

  def mark_failed(job_id, error_message = nil)
    timestamp = now
    execute(
      <<~SQL,
        UPDATE downloads
        SET status = ?, error_message = ?, finished_at = ?, updated_at = ?
        WHERE job_id = ?
      SQL
      ['failed', truncate_error(error_message), timestamp, timestamp, job_id]
    )
  rescue SQLite3::Exception => e
    warn "DownloadsRepository#mark_failed failed: #{e.class}: #{e.message}"
  end

  def find(job_id)
    @db.get_first_row('SELECT * FROM downloads WHERE job_id = ?', [job_id])
  end

  def recent(limit: 20, status: nil)
    normalized_limit = [[limit.to_i, 1].max, 100].min

    if status.nil? || status.to_s.strip.empty?
      @db.execute(
        'SELECT * FROM downloads ORDER BY datetime(created_at) DESC LIMIT ?',
        [normalized_limit]
      )
    else
      @db.execute(
        'SELECT * FROM downloads WHERE status = ? ORDER BY datetime(created_at) DESC LIMIT ?',
        [status, normalized_limit]
      )
    end
  end

  private

  def finish_with_status(job_id, status)
    timestamp = now
    execute(
      <<~SQL,
        UPDATE downloads
        SET status = ?, finished_at = ?, updated_at = ?, error_message = NULL
        WHERE job_id = ?
      SQL
      [status, timestamp, timestamp, job_id]
    )
  rescue SQLite3::Exception => e
    warn "DownloadsRepository#finish_with_status failed: #{e.class}: #{e.message}"
  end

  def execute(sql, binds = [])
    @db.execute(sql, binds)
  end

  def ensure_directory!
    dir = File.dirname(@db_path)
    Dir.mkdir(dir) unless Dir.exist?(dir)
  end

  def ensure_schema!
    execute(<<~SQL)
      CREATE TABLE IF NOT EXISTS downloads (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        job_id TEXT NOT NULL UNIQUE,
        chat_id INTEGER NOT NULL,
        user_id INTEGER,
        source_url TEXT,
        status TEXT NOT NULL,
        error_message TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        started_at TEXT,
        finished_at TEXT
      )
    SQL

    execute('CREATE INDEX IF NOT EXISTS idx_downloads_status ON downloads(status)')
    execute('CREATE INDEX IF NOT EXISTS idx_downloads_chat_id ON downloads(chat_id)')
    execute('CREATE INDEX IF NOT EXISTS idx_downloads_created_at ON downloads(created_at)')
  end

  def now
    Time.now.utc.iso8601
  end

  def truncate_error(error_message)
    return nil if error_message.nil?

    error_message.to_s[0, 1000]
  end
end
