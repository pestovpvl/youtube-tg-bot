require 'tmpdir'
require 'fileutils'
require_relative '../content_repository'

RSpec.describe ContentRepository do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:db_path) { File.join(tmp_dir, 'content.sqlite3') }
  let(:repo) { described_class.new(db_path: db_path) }

  after do
    FileUtils.remove_entry(tmp_dir) if File.exist?(tmp_dir)
  end

  it 'stores and finds a material' do
    id = repo.create_material(
      telegram_user_id: 123,
      chat_id: 456,
      message_id: 789,
      source_type: 'text',
      title: 'Test material',
      original_text: 'Original',
      cleaned_text: 'Cleaned',
      language: 'en'
    )

    material = repo.find_material(id)

    expect(material['telegram_user_id']).to eq(123)
    expect(material['chat_id']).to eq(456)
    expect(material['source_type']).to eq('text')
    expect(material['title']).to eq('Test material')
    expect(material['cleaned_text']).to eq('Cleaned')
    expect(material['language']).to eq('en')
  end

  it 'finds a material only for the owning user and chat' do
    id = repo.create_material(
      telegram_user_id: 123,
      chat_id: 456,
      message_id: 789,
      source_type: 'text',
      title: 'Private material',
      language: 'en'
    )

    expect(repo.find_material_for_user(material_id: id, telegram_user_id: 123, chat_id: 456)['id']).to eq(id)
    expect(repo.find_material_for_user(material_id: id, telegram_user_id: 999, chat_id: 456)).to be_nil
    expect(repo.find_material_for_user(material_id: id, telegram_user_id: 123, chat_id: 999)).to be_nil
  end

  it 'returns the latest material for a user and chat' do
    first_id = repo.create_material(telegram_user_id: 1, chat_id: 2, message_id: 1, source_type: 'text', title: 'First', language: 'en')
    second_id = repo.create_material(telegram_user_id: 1, chat_id: 2, message_id: 2, source_type: 'text', title: 'Second', language: 'en')
    repo.create_material(telegram_user_id: 1, chat_id: 3, message_id: 3, source_type: 'text', title: 'Other chat', language: 'en')

    latest = repo.last_material(telegram_user_id: 1, chat_id: 2)

    expect(first_id).not_to eq(second_id)
    expect(latest['id']).to eq(second_id)
    expect(latest['title']).to eq('Second')
  end

  it 'stores material outputs' do
    material_id = repo.create_material(telegram_user_id: 1, chat_id: 2, message_id: 1, source_type: 'text', title: 'Material', language: 'en')

    repo.create_output(material_id: material_id, output_type: 'summary', content_text: 'Summary')

    output = repo.latest_output(material_id: material_id, output_type: 'summary')
    expect(output['content_text']).to eq('Summary')
    expect(output['output_type']).to eq('summary')
  end

  it 'updates material text fields' do
    material_id = repo.create_material(telegram_user_id: 1, chat_id: 2, message_id: 1, source_type: 'link', title: 'Old', language: 'en')

    repo.update_material_text(material_id: material_id, transcript: 'Transcript', title: 'New')

    material = repo.find_material(material_id)
    expect(material['transcript']).to eq('Transcript')
    expect(material['title']).to eq('New')
  end

  it 'claims and completes transcription atomically' do
    material_id = repo.create_material(telegram_user_id: 1, chat_id: 2, message_id: 1, source_type: 'link', title: 'Video', language: 'en')

    expect(repo.claim_transcription(material_id)).to eq(:claimed)
    expect(repo.claim_transcription(material_id)).to eq(:processing)

    repo.complete_transcription(material_id, 'Transcript')
    material = repo.find_material(material_id)
    expect(material['transcription_status']).to eq('completed')
    expect(material['transcript']).to eq('Transcript')
    expect(repo.claim_transcription(material_id)).to eq(:completed)
  end

  it 'reclaims a stale processing transcription' do
    original_timeout = ENV['TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS']
    ENV['TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS'] = '60'
    material_id = repo.create_material(telegram_user_id: 1, chat_id: 2, message_id: 1, source_type: 'link', title: 'Video', language: 'en')

    expect(repo.claim_transcription(material_id)).to eq(:claimed)
    repo.send(
      :execute,
      "UPDATE materials SET transcription_updated_at = ? WHERE id = ?",
      [(Time.now.utc - 120).iso8601, material_id]
    )

    expect(repo.claim_transcription(material_id)).to eq(:claimed)
  ensure
    ENV['TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS'] = original_timeout
  end

  it 'does not reclaim a recent processing transcription' do
    original_timeout = ENV['TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS']
    ENV['TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS'] = '60'
    material_id = repo.create_material(telegram_user_id: 1, chat_id: 2, message_id: 1, source_type: 'link', title: 'Video', language: 'en')

    expect(repo.claim_transcription(material_id)).to eq(:claimed)
    expect(repo.claim_transcription(material_id)).to eq(:processing)
  ensure
    ENV['TRANSCRIPTION_CLAIM_TIMEOUT_SECONDS'] = original_timeout
  end

  it 'stores user language settings' do
    repo.set_language(telegram_user_id: 123, language: 'ru')

    expect(repo.language_for(123)).to eq('ru')

    repo.set_language(telegram_user_id: 123, language: 'en')

    expect(repo.language_for(123)).to eq('en')
  end
end
