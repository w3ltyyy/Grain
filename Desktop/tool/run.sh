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

case "${1:-macos}" in
  web) exec flutter run -d web-server --web-port 5190 "$DEFINE" ;;
  macos) exec flutter run -d macos "$DEFINE" ;;
  build) exec flutter build "${2:?Platform: linux | windows | macos | web}" --release "$DEFINE" ;;
  *) echo "Usage: tool/run.sh [macos | web | build <platform>]" >&2; exit 1 ;;
esac
