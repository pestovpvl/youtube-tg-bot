#!/usr/bin/env bash
set -euo pipefail

# Exit codes:
# 0  - success
# 2  - docker/docker compose is unavailable
# 3  - target service is not running
# 4  - cookies file is missing or empty in container
# 10 - cookies invalid/expired or sign-in challenge
# 11 - JS runtime/challenge solver issue
# 12 - only image formats available (no playable media)
# 13 - unknown yt-dlp failure

SERVICE="${SERVICE:-poller}"
CHECK_URL="${CHECK_URL:-https://www.youtube.com/watch?v=1H_S6kdVaWQ}"
COOKIES_PATH="${COOKIES_PATH:-/app/cookies.txt}"

echo "[refresh-check] service=${SERVICE}"
echo "[refresh-check] cookies=${COOKIES_PATH}"
echo "[refresh-check] url=${CHECK_URL}"

if ! command -v docker >/dev/null 2>&1; then
  echo "[refresh-check] ERROR: docker is not installed."
  exit 2
fi

if ! docker compose version >/dev/null 2>&1; then
  echo "[refresh-check] ERROR: docker compose plugin is not available."
  exit 2
fi

if ! docker compose ps --status running --services | grep -qx "${SERVICE}"; then
  echo "[refresh-check] ERROR: service '${SERVICE}' is not running. Start it with: docker compose up -d ${SERVICE}"
  exit 3
fi

if ! docker compose exec -T "${SERVICE}" test -s "${COOKIES_PATH}"; then
  echo "[refresh-check] ERROR: cookies file missing/empty at ${COOKIES_PATH} inside container."
  exit 4
fi

set +e
OUTPUT="$(docker compose exec -T "${SERVICE}" yt-dlp --cookies "${COOKIES_PATH}" -F "${CHECK_URL}" 2>&1)"
STATUS=$?
set -e

echo "${OUTPUT}"

if echo "${OUTPUT}" | grep -Eiq "Sign in to confirm|cookies are no longer valid|The provided YouTube account cookies are no longer valid"; then
  echo "[refresh-check] RESULT: FAIL (cookies invalid/expired or sign-in challenge). Refresh cookies.txt."
  exit 10
fi

if echo "${OUTPUT}" | grep -Eiq "No supported JavaScript runtime|challenge solving failed"; then
  echo "[refresh-check] RESULT: FAIL (runtime/challenge solver issue). Check Node 20+ and yt-dlp[default]."
  exit 11
fi

if echo "${OUTPUT}" | grep -Eiq "Only images are available for download"; then
  echo "[refresh-check] RESULT: FAIL (no playable media formats for this account/session). Usually cookie/session issue."
  exit 12
fi

if echo "${OUTPUT}" | grep -Eiq "Available formats for"; then
  echo "[refresh-check] RESULT: OK (cookies look valid)."
  exit 0
fi

if [ "${STATUS}" -eq 0 ]; then
  echo "[refresh-check] RESULT: OK (yt-dlp command succeeded)."
  exit 0
fi

echo "[refresh-check] RESULT: FAIL (unknown yt-dlp error, see output above)."
exit 13
