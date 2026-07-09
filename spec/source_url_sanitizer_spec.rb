require_relative '../source_url_sanitizer'

RSpec.describe SourceUrlSanitizer do
  it 'removes fragments and non-whitelisted query params from youtube watch urls' do
    sanitized = described_class.sanitize('https://www.youtube.com/watch?v=abc123&list=pl1&si=secret#t=10')

    expect(sanitized).to eq('https://www.youtube.com/watch?v=abc123&list=pl1')
  end

  it 'keeps youtu.be path and allowed playlist param only' do
    sanitized = described_class.sanitize('https://youtu.be/abc123?list=pl1&feature=share')

    expect(sanitized).to eq('https://youtu.be/abc123?list=pl1')
  end

  it 'drops query strings for non-youtube urls' do
    sanitized = described_class.sanitize('https://example.com/path?token=secret&utm_source=x')

    expect(sanitized).to eq('https://example.com/path')
  end

  it 'keeps query strings for supported vk urls' do
    sanitized = described_class.sanitize('https://vk.com/video-1_2?z=video-1_2%2Fplaylist_3&from=share')

    expect(sanitized).to eq('https://vk.com/video-1_2?z=video-1_2%2Fplaylist_3&from=share')
  end

  it 'keeps query strings for supported rutube urls' do
    sanitized = described_class.sanitize('https://rutube.ru/video/abc123/?utm_source=share&foo=bar')

    expect(sanitized).to eq('https://rutube.ru/video/abc123/?utm_source=share&foo=bar')
  end

  it 'returns nil for invalid urls that cannot be safely reduced' do
    expect(described_class.sanitize('https://exa mple.com')).to be_nil
  end

  it 'falls back to a queryless url for malformed query encoding' do
    url = 'https://www.youtube.com/watch?v=abc123&bad=%ZZ'

    expect(described_class.sanitize(url)).to eq('https://www.youtube.com/watch')
  end
end
