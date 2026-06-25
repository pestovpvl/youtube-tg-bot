require_relative '../message_content_helper'

RSpec.describe MessageContentHelper do
  describe '.incoming_text' do
    it 'prefers message text' do
      message = double('message', text: '  hello world  ', caption: 'caption')

      expect(described_class.incoming_text(message)).to eq('hello world')
    end

    it 'falls back to caption when text is empty' do
      message = double('message', text: '   ', caption: "  shared caption  ")

      expect(described_class.incoming_text(message)).to eq('shared caption')
    end

    it 'returns an empty string when neither text nor caption is present' do
      message = double('message', text: nil, caption: nil)

      expect(described_class.incoming_text(message)).to eq('')
    end
  end

  describe '.forwarded_text?' do
    it 'returns true for forwarded text messages' do
      message = double('message', forward_date: Time.now)

      expect(described_class.forwarded_text?(message)).to be(true)
    end

    it 'returns false when forward_date is missing' do
      message = double('message', forward_date: nil)

      expect(described_class.forwarded_text?(message)).to be(false)
    end
  end

  describe '.text_preview' do
    it 'truncates the incoming text' do
      message = double('message', text: 'a' * 200, caption: nil)

      expect(described_class.text_preview(message, limit: 10)).to eq('a' * 10)
    end
  end
end
