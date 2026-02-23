#!/usr/bin/env bash
set -euo pipefail

# Exit codes:
# 0  - success
# 2  - docker/docker compose is unavailable
# 3  - target service is not running
# 4  - cookies file is missing or empty in container
# 5  - yt-dlp is missing in container
# 10 - cookies invalid/expired or sign-in challenge
# 11 - JS runtime/challenge solver issue
# 12 - only image formats available (no playable media)
# 13 - unknown yt-dlp failure
# Note: exit codes 1 and 6-9 are intentionally unused/reserved for future expansion.

SERVICE="${SERVICE:-poller}"
DEFAULT_CHECK_URL="https://www.youtube.com/watch?v=1H_S6kdVaWQ"
CHECK_URL="${CHECK_URL:-${DEFAULT_CHECK_URL}}"
COOKIES_PATH="${COOKIES_PATH:-/app/cookies.txt}"

echo "[refresh-check] service=${SERVICE}"
echo "[refresh-check] cookies=${COOKIES_PATH}"
echo "[refresh-check] url=${CHECK_URL}"
if [ "${CHECK_URL}" = "${DEFAULT_CHECK_URL}" ]; then
  echo "[refresh-check] note: using default CHECK_URL; set CHECK_URL to a known-accessible video for your region/account if needed."
fi

if ! [[ "${SERVICE}" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; then
  echo "[refresh-check] ERROR: invalid SERVICE value '${SERVICE}'."
  exit 2
fi

if ! [[ "${CHECK_URL}" =~ ^https?:// ]] || ! [[ "${CHECK_URL}" =~ (youtube\.com|youtu\.be) ]]; then
  echo "[refresh-check] ERROR: CHECK_URL must be a YouTube http(s) URL."
  exit 2
fi

if [[ -z "${COOKIES_PATH}" ]] || [[ "${COOKIES_PATH}" != /* ]] || [[ "${COOKIES_PATH}" == *".."* ]] || [[ "${COOKIES_PATH}" == "~"* ]] || [[ "${COOKIES_PATH}" == *'$'* ]]; then
  echo "[refresh-check] ERROR: COOKIES_PATH must be an absolute path and must not contain '..', '~', or '$'."
  exit 2
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "[refresh-check] ERROR: docker is not installed."
  exit 2
fi

if docker compose version >/dev/null 2>&1; then
  COMPOSE=(docker compose)
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE=(docker-compose)
else
  echo "[refresh-check] ERROR: neither 'docker compose' nor 'docker-compose' is available."
  exit 2
fi

if ! "${COMPOSE[@]}" ps --status running --services | grep -qx "${SERVICE}"; then
  echo "[refresh-check] ERROR: service '${SERVICE}' is not running. Start it with: ${COMPOSE[*]} up -d ${SERVICE}"
  exit 3
fi

if ! "${COMPOSE[@]}" exec -T "${SERVICE}" sh -lc "command -v yt-dlp >/dev/null 2>&1"; then
  echo "[refresh-check] ERROR: yt-dlp is not installed in service '${SERVICE}' container."
  exit 5
fi

if ! "${COMPOSE[@]}" exec -T "${SERVICE}" test -s "${COOKIES_PATH}"; then
  echo "[refresh-check] ERROR: cookies file missing/empty at ${COOKIES_PATH} inside container."
  exit 4
fi

set +e
OUTPUT="$("${COMPOSE[@]}" exec -T "${SERVICE}" yt-dlp --cookies "${COOKIES_PATH}" -F "${CHECK_URL}" 2>&1)"
STATUS=$?
set -euo pipefail

echo "${OUTPUT}"

if echo "${OUTPUT}" | grep -Eiq "Sign in to confirm|The provided YouTube account cookies are no longer valid"; then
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

if [ "${STATUS}" -eq 0 ]; then
  if echo "${OUTPUT}" | grep -Eiq "Available formats for"; then
    echo "[refresh-check] RESULT: OK (cookies look valid)."
  else
    echo "[refresh-check] RESULT: OK (yt-dlp command succeeded)."
  fi
  exit 0
fi

echo "[refresh-check] RESULT: FAIL (unknown yt-dlp error, see output above)."
exit 13
