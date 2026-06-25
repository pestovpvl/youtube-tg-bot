require_relative '../safe_text_helper'

RSpec.describe SafeTextHelper do
  it 'preserves valid UTF-8 bytes tagged as ASCII-8BIT' do
    value = "résumé €".dup.force_encoding(Encoding::ASCII_8BIT)

    result = described_class.safe_text(value)

    expect(result).to eq('résumé €')
    expect(result.encoding).to eq(Encoding::UTF_8)
  end

  it 'scrubs invalid bytes' do
    value = "bad byte \xFF".b

    result = described_class.safe_text(value)

    expect(result).to be_a(String)
    expect(result.encoding).to eq(Encoding::UTF_8)
    expect(result).to include('bad byte')
  end
end
