# Agent Instructions

- This repository is deployed with Docker Compose. When changes affect runtime dependencies, the Dockerfile, docker-compose.yml, yt-dlp/ffmpeg/Node setup, or deployment behavior, validate with Docker commands such as `docker compose config` and `docker compose build`.
- For Ruby code, tests, bot behavior, or documentation tied to behavior, run `make test` or `bundle exec rspec` before finishing. The production Docker image excludes development/test gems, so do not assume RSpec runs inside the default `poller` image unless a test image/profile is added.
- Keep commits focused and use concise imperative commit messages.
- After creating a commit for the user's requested changes, push the current branch when GitHub remote access is available.
- When addressing Copilot PR review feedback, add a PR comment after pushing that starts with `@Copilot` and briefly lists what was fixed.
- Do not change unrelated files or revert user changes unless explicitly asked.
