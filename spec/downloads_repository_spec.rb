require 'tmpdir'
require 'fileutils'
require_relative '../downloads_repository'

RSpec.describe DownloadsRepository do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:db_path) { File.join(tmp_dir, 'downloads.sqlite3') }
  let(:repo) { described_class.new(db_path: db_path) }

  after do
    FileUtils.remove_entry(tmp_dir) if File.exist?(tmp_dir)
  end

  it 'creates a download record with received status' do
    repo.create(
      job_id: 'job-1',
      chat_id: 123,
      user_id: 456,
      source_url: 'https://youtu.be/example',
      status: 'received'
    )

    row = repo.find('job-1')
    expect(row['job_id']).to eq('job-1')
    expect(row['chat_id']).to eq(123)
    expect(row['user_id']).to eq(456)
    expect(row['source_url']).to eq('https://youtu.be/example')
    expect(row['status']).to eq('received')
    expect(row['created_at']).not_to be_nil
    expect(row['updated_at']).not_to be_nil
  end

  it 'tracks processing and final statuses with timestamps' do
    repo.create(job_id: 'job-2', chat_id: 1, user_id: 2, source_url: 'https://youtu.be/x', status: 'received')

    repo.mark_processing('job-2')
    repo.mark_done('job-2')

    row = repo.find('job-2')
    expect(row['status']).to eq('done')
    expect(row['started_at']).not_to be_nil
    expect(row['finished_at']).not_to be_nil
    expect(row['error_message']).to be_nil
  end

  it 'stores a truncated error message for failed jobs' do
    repo.create(job_id: 'job-3', chat_id: 1, user_id: 2, source_url: 'https://youtu.be/x', status: 'received')

    repo.mark_failed('job-3', 'x' * 1_500)

    row = repo.find('job-3')
    expect(row['status']).to eq('failed')
    expect(row['error_message'].length).to eq(1000)
    expect(row['finished_at']).not_to be_nil
  end

  it 'uses DATABASE_URL from the current environment at initialization time' do
    env_db_path = File.join(tmp_dir, 'from-env.sqlite3')
    original = ENV['DATABASE_URL']
    ENV['DATABASE_URL'] = env_db_path

    dynamic_repo = described_class.new
    dynamic_repo.create(job_id: 'job-4', chat_id: 1, user_id: 2, source_url: 'https://youtu.be/x', status: 'received')

    expect(File.exist?(env_db_path)).to be(true)
    expect(dynamic_repo.find('job-4')['job_id']).to eq('job-4')
  ensure
    ENV['DATABASE_URL'] = original
  end
end
