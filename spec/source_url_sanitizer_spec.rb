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

  it 'returns the original value for invalid urls' do
    expect(described_class.sanitize('https://exa mple.com')).to eq('https://exa mple.com')
  end

  it 'returns the original value for malformed query encoding' do
    url = 'https://www.youtube.com/watch?v=abc123&bad=%ZZ'

    expect(described_class.sanitize(url)).to eq(url)
  end
end
