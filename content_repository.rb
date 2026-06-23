require 'sqlite3'
require 'time'
require 'fileutils'
require 'json'
require_relative 'sqlite_database_lock'

class ContentRepository
  DEFAULT_DB_PATH = 'db/downloads.sqlite3'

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
  end

  def normalize_language(language)
    language.to_s.downcase.start_with?('ru') ? 'ru' : 'en'
  end

  def now
    Time.now.utc.iso8601
  end
end
