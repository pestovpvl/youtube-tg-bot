# Agent Instructions

- This repository is deployed with Docker Compose. When changes affect runtime dependencies, the Dockerfile, docker-compose.yml, yt-dlp/ffmpeg/Node setup, or deployment behavior, validate with Docker commands such as `docker compose config` and `docker compose build`.
- For Ruby code, tests, bot behavior, or documentation tied to behavior, run `make test` or `bundle exec rspec` before finishing. The production Docker image excludes development/test gems, so do not assume RSpec runs inside the default `poller` image unless a test image/profile is added.
- Keep commits focused and use concise imperative commit messages.
- Never commit or push directly to `main`. Create a dedicated feature/fix branch and open a pull request targeting `main`.
- After creating a commit for the user's requested changes, push the current branch when GitHub remote access is available.
- When addressing Copilot PR review feedback, do not rely on a PR comment to request another Copilot review. After pushing fixes, request a new Copilot review through GitHub's reviewer UI or the GitHub reviewer API/CLI flow. For the API flow, request `copilot-pull-request-reviewer[bot]`, then verify through the requested-reviewers API that `Copilot` was accepted. Report that the repeat Copilot review was successfully requested; if the reviewer request is unavailable or rejected, tell the user. A PR comment may still be added as a human-readable summary, but it does not request review by itself.
- When asked to iterate on Copilot PR feedback automatically, use this bounded review loop:
  1. Record the current PR head SHA and the IDs/timestamps of reviews and inline comments already handled.
  2. Before each review check or fix cycle, run `git fetch origin`, verify that the local feature branch matches its remote branch, and sync the feature branch with the latest `origin/main` before making changes. After a rebase, rerun tests and update the remote feature branch with `--force-with-lease`, never an unrestricted force push.
  3. Check for a Copilot review of the current head. If it is not ready, wait 5 minutes and check again. If it is still not ready, wait another 5 minutes and check once more. Stop and report the timeout if no current-head review is available after those two waits.
  4. Classify each new comment as `fix`, `minor/no action`, `reject with reason`, or `needs user decision`. Do not apply suggestions blindly.
  5. For valid fixes, update the code, add regression tests, run the required test and Docker validation commands, and do not push while tests are failing.
  6. Commit the focused fixes, push the feature branch, request another Copilot review through the reviewer API, and verify that `Copilot` appears in the requested-reviewers response.
  7. Repeat until there are no new comments, only minor/no-action comments remain, remaining comments are rejected with a documented technical reason, user input is required, or five fix/re-review iterations have completed.
  8. Never merge automatically. Report applied fixes, intentionally skipped suggestions, validation results, and the final stopping condition.
- Do not change unrelated files or revert user changes unless explicitly asked.
