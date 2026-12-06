#!/usr/bin/env bash
# Jellyfin library rescan helper.
# Usage: jellyfin-rescan.sh [refresh|status]
#
# The API key is read from JELLYFIN_API_KEY in the environment, or else from
# the file named by JELLYFIN_ENV_FILE (default ./jellyfin.env, see
# jellyfin.env.example). The key is never printed.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/config.sh
. "$SCRIPT_DIR/lib/config.sh"
if [ -z "${JELLYFIN_API_KEY:-}" ]; then
  [ -r "$JELLYFIN_ENV_FILE" ] || { echo "missing $JELLYFIN_ENV_FILE (and JELLYFIN_API_KEY is not set)" >&2; exit 2; }
  # shellcheck disable=SC1090
  . "$JELLYFIN_ENV_FILE"
fi
[ -n "${JELLYFIN_API_KEY:-}" ] || { echo "JELLYFIN_API_KEY not set" >&2; exit 2; }
AUTH="Authorization: MediaBrowser Token=\"$JELLYFIN_API_KEY\""
case "${1:-refresh}" in
  refresh)
    code=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "$AUTH" "$JF_URL/Library/Refresh")
    [ "$code" = 204 ] || [ "$code" = 200 ] || { echo "refresh failed: HTTP $code" >&2; exit 1; }
    echo "refresh started (HTTP $code)";;
  status)
    curl -sf -H "$AUTH" "$JF_URL/ScheduledTasks" | python3 -c '
import json,sys
t=[x for x in json.load(sys.stdin) if x.get("Name")=="Scan Media Library"]
if not t: sys.exit("Scan Media Library task not found")
t=t[0]; r=t.get("LastExecutionResult") or {}
print("State:",t.get("State"))
print("CurrentProgressPercentage:",t.get("CurrentProgressPercentage"))
print("LastExecutionResult:",r.get("Status"),r.get("EndTimeUtc"),r.get("ErrorMessage") or "")' || { echo "status failed" >&2; exit 1; };;
  *) echo "usage: $0 [refresh|status]" >&2; exit 64;;
esac
