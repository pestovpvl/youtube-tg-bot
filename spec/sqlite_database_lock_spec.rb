require_relative '../sqlite_database_lock'

RSpec.describe SQLiteDatabaseLock do
  it 'returns the same mutex for equivalent paths' do
    first = described_class.for('db/downloads.sqlite3')
    second = described_class.for(File.join(Dir.pwd, 'db', 'downloads.sqlite3'))

    expect(first).to equal(second)
  end
end
