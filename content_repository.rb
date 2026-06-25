require 'sqlite3'
require 'time'
require 'fileutils'
require 'json'
require_relative 'sqlite_database_lock'

class ContentRepository
  DEFAULT_DB_PATH = 'db/downloads.sqlite3'
  DEFAULT_TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS = 3600

  def initialize(db_path: nil)
    @db_path = db_path || ENV.fetch('DATABASE_URL', DEFAULT_DB_PATH)
    @db_mutex = SQLiteDatabaseLock.for(@db_path)
    ensure_directory!
    @db = SQLite3::Database.new(@db_path)
    @db.results_as_hash = true
    @db.busy_timeout = 5000
    @db_mutex.synchronize { ensure_schema! }
  end

  def create_material(telegram_user_id:, chat_id:, message_id:, source_type:, language:, source_url: nil, title: nil, original_text: nil, cleaned_text: nil, transcript: nil)
    timestamp = now
    @db_mutex.synchronize do
      execute(
        <<~SQL,
          INSERT INTO materials (
            telegram_user_id, chat_id, message_id, source_type, source_url,
            title, original_text, cleaned_text, transcript, language, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        SQL
        [
          telegram_user_id, chat_id, message_id, source_type, source_url,
          title, original_text, cleaned_text, transcript, language, timestamp
        ]
      )
      @db.last_insert_row_id
    end
  rescue SQLite3::Exception => e
    warn "ContentRepository#create_material failed: #{e.class}: #{e.message}"
    nil
  end

  def find_material(material_id)
    @db_mutex.synchronize do
      @db.get_first_row('SELECT * FROM materials WHERE id = ?', [material_id])
    end
  end

  def find_material_for_user(material_id:, telegram_user_id:, chat_id:)
    @db_mutex.synchronize do
      @db.get_first_row(
        <<~SQL,
          SELECT * FROM materials
          WHERE id = ? AND telegram_user_id = ? AND chat_id = ?
          LIMIT 1
        SQL
        [material_id, telegram_user_id, chat_id]
      )
    end
  end

  def update_material_text(material_id:, cleaned_text: nil, transcript: nil, title: nil)
    assignments = []
    binds = []

    unless cleaned_text.nil?
      assignments << 'cleaned_text = ?'
      binds << cleaned_text
    end

    unless transcript.nil?
      assignments << 'transcript = ?'
      binds << transcript
    end

    unless title.nil?
      assignments << 'title = ?'
      binds << title
    end

    return false if assignments.empty?

    binds << material_id
    @db_mutex.synchronize do
      execute("UPDATE materials SET #{assignments.join(', ')} WHERE id = ?", binds)
    end
    true
  rescue SQLite3::Exception => e
    warn "ContentRepository#update_material_text failed: #{e.class}: #{e.message}"
    false
  end

  def claim_transcription(material_id)
    timestamp = now
    stale_before = (Time.parse(timestamp) - transcription_claim_timeout_seconds).utc.iso8601
    @db_mutex.synchronize do
      execute(
        <<~SQL,
          UPDATE materials
          SET transcription_status = 'processing',
              transcription_error = NULL,
              transcription_updated_at = ?
          WHERE id = ?
            AND (transcript IS NULL OR TRIM(transcript) = '')
            AND (
              transcription_status IS NULL
              OR transcription_status != 'processing'
              OR transcription_updated_at IS NULL
              OR transcription_updated_at <= ?
            )
        SQL
        [timestamp, material_id, stale_before]
      )
      return :claimed if @db.changes == 1

      row = @db.get_first_row(
        'SELECT transcript, transcription_status FROM materials WHERE id = ? LIMIT 1',
        [material_id]
      )
      return :missing unless row
      return :completed unless row['transcript'].to_s.strip.empty?
      return :processing if row['transcription_status'] == 'processing'

      :unavailable
    end
  rescue SQLite3::Exception => e
    warn "ContentRepository#claim_transcription failed: #{e.class}: #{e.message}"
    :unavailable
  end

  def complete_transcription(material_id, transcript)
    update_transcription_state(material_id, status: 'completed', transcript: transcript)
  end

  def fail_transcription(material_id, error)
    update_transcription_state(material_id, status: 'failed', error: error.to_s[0, 1000])
  end

  def last_material(telegram_user_id:, chat_id:)
    @db_mutex.synchronize do
      @db.get_first_row(
        <<~SQL,
          SELECT * FROM materials
          WHERE telegram_user_id = ? AND chat_id = ?
          ORDER BY created_at DESC, id DESC
          LIMIT 1
        SQL
        [telegram_user_id, chat_id]
      )
    end
  end

  def create_output(material_id:, output_type:, content_text: nil, audio_file_id: nil, metadata: nil)
    timestamp = now
    metadata_json = metadata.nil? ? nil : JSON.generate(metadata)

    @db_mutex.synchronize do
      execute(
        <<~SQL,
          INSERT INTO material_outputs (
            material_id, output_type, content_text, audio_file_id, metadata, created_at
          ) VALUES (?, ?, ?, ?, ?, ?)
        SQL
        [material_id, output_type, content_text, audio_file_id, metadata_json, timestamp]
      )
      @db.last_insert_row_id
    end
  rescue SQLite3::Exception => e
    warn "ContentRepository#create_output failed: #{e.class}: #{e.message}"
    nil
  end

  def latest_output(material_id:, output_type:)
    @db_mutex.synchronize do
      @db.get_first_row(
        <<~SQL,
          SELECT * FROM material_outputs
          WHERE material_id = ? AND output_type = ?
          ORDER BY created_at DESC, id DESC
          LIMIT 1
        SQL
        [material_id, output_type]
      )
    end
  end

  def set_language(telegram_user_id:, language:)
    normalized = normalize_language(language)
    timestamp = now

    @db_mutex.synchronize do
      execute(
        <<~SQL,
          INSERT INTO user_settings (telegram_user_id, language, created_at, updated_at)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(telegram_user_id) DO UPDATE SET
            language = excluded.language,
            updated_at = excluded.updated_at
        SQL
        [telegram_user_id, normalized, timestamp, timestamp]
      )
    end

    normalized
  rescue SQLite3::Exception => e
    warn "ContentRepository#set_language failed: #{e.class}: #{e.message}"
    nil
  end

  def language_for(telegram_user_id)
    return nil if telegram_user_id.nil?

    @db_mutex.synchronize do
      row = @db.get_first_row(
        'SELECT language FROM user_settings WHERE telegram_user_id = ? LIMIT 1',
        [telegram_user_id]
      )
      row && row['language']
    end
  end

  private

  def execute(sql, binds = [])
    @db.execute(sql, binds)
  end

  def ensure_directory!
    FileUtils.mkdir_p(File.dirname(@db_path))
  end

  def ensure_schema!
    execute(<<~SQL)
      CREATE TABLE IF NOT EXISTS materials (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        telegram_user_id INTEGER,
        chat_id INTEGER NOT NULL,
        message_id INTEGER,
        source_type TEXT NOT NULL,
        source_url TEXT,
        title TEXT,
        original_text TEXT,
        cleaned_text TEXT,
        transcript TEXT,
        language TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    SQL

    execute(<<~SQL)
      CREATE TABLE IF NOT EXISTS material_outputs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        material_id INTEGER NOT NULL,
        output_type TEXT NOT NULL,
        content_text TEXT,
        audio_file_id TEXT,
        metadata TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY(material_id) REFERENCES materials(id)
      )
    SQL

    execute(<<~SQL)
      CREATE TABLE IF NOT EXISTS user_settings (
        telegram_user_id INTEGER PRIMARY KEY,
        language TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    SQL

    execute('CREATE INDEX IF NOT EXISTS idx_materials_user_chat ON materials(telegram_user_id, chat_id, created_at)')
    execute('CREATE INDEX IF NOT EXISTS idx_material_outputs_material_type ON material_outputs(material_id, output_type, created_at)')
    ensure_material_column!('transcription_status', 'TEXT')
    ensure_material_column!('transcription_error', 'TEXT')
    ensure_material_column!('transcription_updated_at', 'TEXT')
  end

  def ensure_material_column!(name, type)
    columns = @db.table_info('materials').map { |column| column['name'] }
    execute("ALTER TABLE materials ADD COLUMN #{name} #{type}") unless columns.include?(name)
  end

  def update_transcription_state(material_id, status:, transcript: nil, error: nil)
    assignments = [
      'transcription_status = ?',
      'transcription_error = ?',
      'transcription_updated_at = ?'
    ]
    binds = [status, error, now]
    unless transcript.nil?
      assignments << 'transcript = ?'
      binds << transcript
    end
    binds << material_id

    @db_mutex.synchronize do
      execute("UPDATE materials SET #{assignments.join(', ')} WHERE id = ?", binds)
      return @db.changes == 1
    end
  rescue SQLite3::Exception => e
    warn "ContentRepository#update_transcription_state failed: #{e.class}: #{e.message}"
    false
  end

  def transcription_claim_timeout_seconds
    raw = ENV['TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS'].to_s.strip
    value = raw.match?(/\A\d+\z/) ? raw.to_i : DEFAULT_TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS
    [value, 60].max
  end

  def normalize_language(language)
    language.to_s.downcase.start_with?('ru') ? 'ru' : 'en'
  end

  def now
    Time.now.utc.iso8601
  end
end
