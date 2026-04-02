# Audio Tube Bot Makefile

LIMIT ?= 20

.PHONY: test test-coverage lint clean install test-setup refresh-check refresh-check-cron refresh-check-cron-show dev test-file test-focus downloads-history downloads-failures

# Install dependencies
install:
	bundle install

# Setup test environment
test-setup:
	mkdir -p spec/vcr
	bundle install

# Run all tests
test:
	bundle exec rspec

# Run tests with coverage
test-coverage:
	bundle exec rspec --format documentation

# Run specific test file
test-file:
	@if [ -z "$(FILE)" ]; then \
		echo "Usage: make test-file FILE=spec/youtube_downloader_spec.rb"; \
		exit 1; \
	fi
	bundle exec rspec $(FILE)

# Run focused tests
test-focus:
	bundle exec rspec --tag focus

# Lint code (requires rubocop)
lint:
	@if command -v rubocop >/dev/null 2>&1; then \
		rubocop; \
	else \
		echo "RuboCop not installed. Add to Gemfile to enable linting."; \
	fi

# Clean up temporary files
clean:
	rm -rf downloads/tmp_*
	find spec/vcr -name "*.yml" -type f -mtime +7 -delete 2>/dev/null || true

# Development workflow
dev: test-setup test-coverage

# Validate YouTube cookies inside running poller container
# Optional vars:
# - SERVICE=poller
# - CHECK_URL=https://www.youtube.com/watch?v=...
# - COOKIES_PATH=/app/cookies.txt
refresh-check:
	SERVICE="$(SERVICE)" CHECK_URL="$(CHECK_URL)" COOKIES_PATH="$(COOKIES_PATH)" ./scripts/refresh_check.sh

# Install cron check (runs hourly by default, logs to /var/log/audio-tube-bot-refresh-check.log)
# Optional vars:
# - CRON_SCHEDULE="0 * * * *"
# - CRON_LOG=/var/log/audio-tube-bot-refresh-check.log
refresh-check-cron:
	@CRON_SCHEDULE="$${CRON_SCHEDULE:-0 * * * *}"; \
	CRON_LOG="$${CRON_LOG:-/var/log/audio-tube-bot-refresh-check.log}"; \
	LINE="$$CRON_SCHEDULE PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin [ -d '$(PWD)' ] && cd '$(PWD)' && make refresh-check >> $$CRON_LOG 2>&1 # AUDIO_TUBE_BOT_REFRESH_CHECK"; \
	if ( crontab -l 2>/dev/null | grep -v "AUDIO_TUBE_BOT_REFRESH_CHECK" ; echo "$$LINE" ) | crontab -; then \
		echo "Installed cron entry:"; \
		echo "$$LINE"; \
	else \
		STATUS=$$?; \
		echo "Failed to install cron entry (crontab exit code $$STATUS)" >&2; \
		exit $$STATUS; \
	fi

# Show currently installed refresh-check cron entry
refresh-check-cron-show:
	@crontab -l 2>/dev/null | grep "AUDIO_TUBE_BOT_REFRESH_CHECK" || echo "No refresh-check cron entry found."

# Show recent download history from SQLite
# Optional vars:
# - LIMIT=20
# - STATUS=failed
downloads-history:
	LIMIT="$(LIMIT)" STATUS="$(STATUS)" bundle exec ruby ./scripts/downloads_history.rb

# Shortcut for recent failed downloads
# Optional vars:
# - LIMIT=20
downloads-failures:
	LIMIT="$(LIMIT)" STATUS=failed bundle exec ruby ./scripts/downloads_history.rb
