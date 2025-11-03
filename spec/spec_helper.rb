require 'simplecov'
SimpleCov.start

require 'rspec'
require 'webmock/rspec'
require 'vcr'

WebMock.disable_net_connect!(allow_localhost: true)

VCR.configure do |config|
  config.cassette_library_dir = 'spec/vcr'
  config.hook_into :webmock
  config.configure_rspec_metadata!
  config.filter_sensitive_data('<TELEGRAM_TOKEN>') { ENV['TELEGRAM_TOKEN'] }
  # Allow HTTP connections when no cassette is in use to avoid VCR errors
  config.allow_http_connections_when_no_cassette = true
end

RSpec.configure do |config|
  config.filter_run_when_matching :focus
  config.order = :random
  Kernel.srand config.seed
  
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end
  
  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end
  
  config.shared_context_metadata_behavior = :apply_to_host_groups
  
  config.before(:each) do
    # Mock environment variables
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('TELEGRAM_TOKEN').and_return('test_token')
    allow(ENV).to receive(:[]).with('MAX_PLAYLIST_ITEMS').and_return('20')
    allow(ENV).to receive(:[]).with('YTDLP_BROWSER').and_return(nil)
    allow(ENV).to receive(:[]).with('TG_PROXY').and_return(nil)
  end
end
