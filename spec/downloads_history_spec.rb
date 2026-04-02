require 'tmpdir'
require 'fileutils'
require 'English'
require_relative '../downloads_repository'

RSpec.describe 'downloads history script' do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:db_path) { File.join(tmp_dir, 'downloads.sqlite3') }

  after do
    FileUtils.remove_entry(tmp_dir) if File.exist?(tmp_dir)
  end

  it 'prints recent failed downloads with error details' do
    repo = DownloadsRepository.new(db_path: db_path)
    repo.create(job_id: 'job-1', chat_id: 10, user_id: 20, source_url: 'https://youtu.be/a', status: 'received')
    repo.mark_failed('job-1', 'yt-dlp failed')

    output = `DATABASE_URL=#{db_path} STATUS=failed LIMIT=5 bundle exec ruby ./scripts/downloads_history.rb`

    expect($CHILD_STATUS.exitstatus).to eq(0)
    expect(output).to include('job_id')
    expect(output).to include('job-1')
    expect(output).to include('failed')
    expect(output).to include('yt-dlp failed')
  end
end
