require_relative '../download_manager'

RSpec.describe DownloadManager do
  let(:manager) { described_class.new(max_concurrent: 2) }

  it 'reserves a slot and returns job id' do
    status, state = manager.reserve(1, 10)
    expect(status).to eq(:reserved)
    expect(state[:job_id]).to be_a(String)
  end

  it 'returns active when a chat already has a download' do
    manager.reserve(1, 10)
    status, _state = manager.reserve(1, 10)
    expect(status).to eq(:active)
  end

  it 'returns over_capacity when max is reached' do
    manager.reserve(1, 10)
    manager.reserve(2, 20)
    status, _state = manager.reserve(3, 30)
    expect(status).to eq(:over_capacity)
  end

  it 'tracks stop button state' do
    _status, state = manager.reserve(1, 10)
    expect(state[:has_stop_button]).to be(false)
    manager.set_has_stop_button(1, true)
    status, state2 = manager.reserve(1, 10)
    expect(status).to eq(:active)
    expect(state2[:has_stop_button]).to be(true)
  end

  it 'cancels only for matching user and job' do
    _status, state = manager.reserve(1, 10)
    job_id = state[:job_id]
    expect(manager.cancel(1, job_id, 999)).to eq(:not_owner)
    expect(manager.cancel(1, 'bad', 10)).to eq(:not_found)
    expect(manager.cancel(1, job_id, 10)).to eq(:canceled)
    expect(manager.canceled?(1, job_id)).to be(true)
  end

  it 'clears finished jobs' do
    manager.reserve(1, 10)
    manager.finish(1)
    status, _state = manager.reserve(1, 10)
    expect(status).to eq(:reserved)
  end
end
