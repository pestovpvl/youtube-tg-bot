# Agent Instructions

- This repository is deployed with Docker Compose. When changes affect runtime dependencies, the Dockerfile, docker-compose.yml, yt-dlp/ffmpeg/Node setup, or deployment behavior, validate with Docker commands such as `docker compose config` and `docker compose build`.
- For Ruby code, tests, bot behavior, or documentation tied to behavior, run `make test` or `bundle exec rspec` before finishing. The production Docker image excludes development/test gems, so do not assume RSpec runs inside the default `poller` image unless a test image/profile is added.
- Keep commits focused and use concise imperative commit messages.
- Never commit or push directly to `main`. Create a dedicated feature/fix branch and open a pull request targeting `main`.
- After creating a commit for the user's requested changes, push the current branch when GitHub remote access is available.
- When addressing Copilot PR review feedback, do not rely on a PR comment to request another Copilot review. After pushing fixes, request a new Copilot review through GitHub's reviewer UI or the GitHub reviewer API/CLI flow. For the API flow, request `copilot-pull-request-reviewer[bot]`, then verify through the requested-reviewers API that `Copilot` was accepted. Report that the repeat Copilot review was successfully requested; if the reviewer request is unavailable or rejected, tell the user. A PR comment may still be added as a human-readable summary, but it does not request review by itself.
- Do not change unrelated files or revert user changes unless explicitly asked.
