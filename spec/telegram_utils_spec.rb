require_relative '../telegram_utils'

RSpec.describe TelegramUtils do
  before do
    unless defined?(Telegram::Bot::Exceptions::ResponseError)
      module Telegram
        module Bot
          module Exceptions
          end
        end
      end
    end
  end

  it 'does not retry on 429 when sleep_on_retry is false' do
    error_class = Class.new(StandardError) do
      attr_reader :error_code, :parameters

      def initialize
        @error_code = 429
        @parameters = { 'retry_after' => 1 }
        super('Too Many Requests')
      end
    end
    stub_const('Telegram::Bot::Exceptions::ResponseError', error_class)

    api = double('api')
    calls = 0
    allow(api).to receive(:send_message) do
      calls += 1
      raise error_class.new if calls == 1
      true
    end

    result = described_class.send_message_with_retry(api, 1, 'hi', max_retries: 1, sleep_on_retry: false)
    expect(result).to be(false)
    expect(calls).to eq(1)
  end

  it 'does not retry when error code is not 429' do
    error_class = Class.new(StandardError) do
      attr_reader :error_code, :parameters

      def initialize
        @error_code = 400
        @parameters = {}
        super('Bad Request')
      end
    end
    stub_const('Telegram::Bot::Exceptions::ResponseError', error_class)

    api = double('api')
    allow(api).to receive(:send_message).and_raise(error_class.new)

    result = described_class.send_message_with_retry(api, 1, 'hi', max_retries: 1, sleep_on_retry: false)
    expect(result).to be(false)
  end

  it 'retries when sleeping is enabled and retry_after is acceptable' do
    error_class = Class.new(StandardError) do
      attr_reader :error_code, :parameters

      def initialize
        @error_code = 429
        @parameters = { 'retry_after' => 1 }
        super('Too Many Requests')
      end
    end
    stub_const('Telegram::Bot::Exceptions::ResponseError', error_class)
    stub_const('TelegramUtils::MAX_RETRY_AFTER', 5)

    api = double('api')
    calls = 0
    allow(api).to receive(:send_message) do
      calls += 1
      raise error_class.new if calls == 1
      true
    end

    allow(described_class).to receive(:sleep)

    result = described_class.send_message_with_retry(api, 1, 'hi', max_retries: 1, sleep_on_retry: true)
    expect(result).to be(true)
    expect(calls).to eq(2)
  end

  it 'does not retry when retry_after is nil' do
    error_class = Class.new(StandardError) do
      attr_reader :error_code, :parameters

      def initialize
        @error_code = 429
        @parameters = { 'retry_after' => nil }
        super('Too Many Requests')
      end
    end
    stub_const('Telegram::Bot::Exceptions::ResponseError', error_class)
    stub_const('TelegramUtils::MAX_RETRY_AFTER', 5)

    api = double('api')
    allow(api).to receive(:send_message).and_raise(error_class.new)
    allow(described_class).to receive(:sleep)

    result = described_class.send_message_with_retry(api, 1, 'hi', max_retries: 2, sleep_on_retry: true)
    expect(result).to be(false)
    expect(described_class).not_to have_received(:sleep)
  end

  it 'does not retry when retry_after exceeds max' do
    error_class = Class.new(StandardError) do
      attr_reader :error_code, :parameters

      def initialize
        @error_code = 429
        @parameters = { 'retry_after' => 99 }
        super('Too Many Requests')
      end
    end
    stub_const('Telegram::Bot::Exceptions::ResponseError', error_class)
    stub_const('TelegramUtils::MAX_RETRY_AFTER', 5)

    api = double('api')
    allow(api).to receive(:send_message).and_raise(error_class.new)
    allow(described_class).to receive(:sleep)

    result = described_class.send_message_with_retry(api, 1, 'hi', max_retries: 2, sleep_on_retry: true)
    expect(result).to be(false)
    expect(described_class).not_to have_received(:sleep)
  end

  it 'retries up to max_retries times for consecutive 429' do
    error_class = Class.new(StandardError) do
      attr_reader :error_code, :parameters

      def initialize
        @error_code = 429
        @parameters = { 'retry_after' => 1 }
        super('Too Many Requests')
      end
    end
    stub_const('Telegram::Bot::Exceptions::ResponseError', error_class)
    stub_const('TelegramUtils::MAX_RETRY_AFTER', 5)

    api = double('api')
    calls = 0
    allow(api).to receive(:send_message) do
      calls += 1
      raise error_class.new if calls <= 3
      true
    end

    allow(described_class).to receive(:sleep)

    result = described_class.send_message_with_retry(api, 1, 'hi', max_retries: 3, sleep_on_retry: true)
    expect(result).to be(true)
    expect(calls).to eq(4)
    expect(described_class).to have_received(:sleep).with(1).exactly(3).times
  end

  describe TelegramUtils::ProgressNotifier do
    it 'throttles progress updates and suppresses duplicate text' do
      api = double('api')
      times = [0.0, 1.0, 4.0, 8.0]
      notifier = described_class.new(api, 1, min_interval: 3, clock: -> { times.shift })
      allow(TelegramUtils).to receive(:send_message_with_retry).and_return(true)

      expect(notifier.notify('Checking')).to be(true)
      expect(notifier.notify('Preparing')).to be(false)
      expect(notifier.notify('Preparing')).to be(true)
      expect(notifier.notify('Preparing')).to be(false)

      expect(TelegramUtils).to have_received(:send_message_with_retry)
        .with(api, 1, 'Checking', max_retries: 1, sleep_on_retry: true)
      expect(TelegramUtils).to have_received(:send_message_with_retry)
        .with(api, 1, 'Preparing', max_retries: 1, sleep_on_retry: true)
    end

    it 'does not throttle a retry after a failed send' do
      api = double('api')
      times = [0.0, 0.1]
      notifier = described_class.new(api, 1, min_interval: 3, clock: -> { times.shift })
      allow(TelegramUtils).to receive(:send_message_with_retry).and_return(false, true)

      expect(notifier.notify('Checking')).to be(false)
      expect(notifier.notify('Checking')).to be(true)
    end
  end
end
