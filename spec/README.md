# Testing Guide

This directory contains the test suite for the audio-tube-bot.

## Setup

1. Install test dependencies:
   ```bash
   bundle install
   ```

2. Run the tests:
   ```bash
   bundle exec rspec
   ```

3. Run with coverage:
   ```bash
   bundle exec rspec --format documentation
   ```

## Test Structure

- `spec/youtube_downloader_spec.rb` - Tests for YouTube downloading functionality
- `spec/locales_spec.rb` - Tests for internationalization
- `spec/bot_integration_spec.rb.disabled` - Integration tests for the main bot logic (currently disabled)
- `spec/support/test_helpers.rb` - Shared test utilities

_The following test files are planned for future implementation:_
- `spec/messenger_spec.rb` - Tests for Telegram message sending
- `spec/file_worker_spec.rb` - Tests for audio file processing
## Coverage

The test suite aims for high coverage of:
- Core business logic
- Error handling
- Edge cases
- Internationalization

## VCR Cassettes

Tests that make external HTTP requests use VCR to record/playback interactions:

- Cassettes stored in `spec/vcr/`
- Run with `VCR_MODE=record` to update cassettes

## Running Individual Tests

```bash
# Run specific test file
bundle exec rspec spec/youtube_downloader_spec.rb

# Run specific test line
bundle exec rspec spec/youtube_downloader_spec.rb:15

# Run with focus tag
bundle exec rspec --tag focus
```
