# Audio Tube Bot Makefile

.PHONY: test test-coverage lint clean install test-setup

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
