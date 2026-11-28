#!/bin/bash
# Runs Grain Desktop with the TMDB key from App/Config/Secrets.xcconfig.
#
#   tool/run.sh                 macOS window (development)
#   tool/run.sh web             web server on http://localhost:5190
#   tool/run.sh build linux     release build (linux | windows | macos | web)
#
# The key is passed with --dart-define and never printed.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

SECRETS="../App/Config/Secrets.xcconfig"
TOKEN="${TMDB_TOKEN:-}"
if [[ -z "$TOKEN" && -f "$SECRETS" ]]; then
  TOKEN="$(sed -n 's/^[[:space:]]*TMDB_READ_TOKEN[[:space:]]*=[[:space:]]*//p' "$SECRETS" | head -1 | tr -d '[:space:]')"
fi
[[ -n "$TOKEN" ]] || { echo "✗ No TMDB key: set TMDB_TOKEN or fill App/Config/Secrets.xcconfig" >&2; exit 1; }
DEFINE="--dart-define=TMDB_TOKEN=${TOKEN}"
# Another sync server for testing: GRAIN_SYNC_URL=http://127.0.0.1:8095/sync/v1/
EXTRA=()
[[ -n "${GRAIN_SYNC_URL:-}" ]] && EXTRA+=("--dart-define=GRAIN_SYNC_URL=${GRAIN_SYNC_URL}")

case "${1:-macos}" in
  web) exec flutter run -d web-server --web-port 5190 "$DEFINE" ${EXTRA[@]+"${EXTRA[@]}"} ;;
  macos) exec flutter run -d macos "$DEFINE" ${EXTRA[@]+"${EXTRA[@]}"} ;;
  build) exec flutter build "${2:?Platform: linux | windows | macos | web}" --release "$DEFINE" ${EXTRA[@]+"${EXTRA[@]}"} ;;
  *) echo "Usage: tool/run.sh [macos | web | build <platform>]" >&2; exit 1 ;;
esac
