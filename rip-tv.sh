#!/bin/bash
# Copy TV episodes from a disc into the Jellyfin TV folder.
#
# Usage: rip-tv.sh "Show (Year)" season dev idx:ep [idx:ep ...]
#   e.g. rip-tv.sh "Example Show (1999)" 1 dev:/dev/sr1 0:5 1:6 2:7
#   idx  makemkvcon title index on the disc
#   ep   episode number; use a-b for a double episode (S01E05-E06)
#
# Output: $TV_DIR/Show (Year)/Season NN/Show (Year) - SNNEMM.mkv
# The TV folder must be the path of a Jellyfin library of type "TV Shows".
#
# Environment (all optional):
#   RIP_TV_DIR     write here instead of $TV_DIR (rip-and-replace.sh uses a staging tree)
#   RIP_JOB_DIR    use this as the working directory (set by rip-and-replace.sh)
#   RIP_PHASE_FILE if set, "rip" is written to it for the watchdog
#   RIP_KEEP_LANG  keep only this audio/subtitle language (default: keep all tracks)
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/config.sh
. "$SCRIPT_DIR/lib/config.sh"
# shellcheck source=lib/remux.sh
. "$SCRIPT_DIR/lib/remux.sh"

[ $# -ge 4 ] || { echo "usage: $0 \"Show (Year)\" season dev idx:ep [idx:ep ...]" >&2; exit 64; }
SHOW="$1"; S=$(printf '%02d' "$2"); DEV="$3"; shift 3
MKV="$MAKEMKV_BIN"; FF="$FFMPEG_DIR"
D="${RIP_TV_DIR:-$TV_DIR}/$SHOW/Season $S"
[ -z "${RIP_PHASE_FILE:-}" ] || printf 'rip\n' > "$RIP_PHASE_FILE"
for P in "$@"; do
  T="${P%%:*}"; EP="${P##*:}"; if [[ "$EP" == *-* ]]; then E=$(printf '%02d-E%02d' "${EP%-*}" "${EP#*-}"); else E=$(printf '%02d' "$EP"); fi
  NAME="$SHOW - S${S}E${E}"
  W="${RIP_JOB_DIR:-$RIPPING_DIR/$(echo "$NAME" | tr -cd '[:alnum:]')}"
  LOG="$LOG_DIR/$NAME.log"
  mkdir -p "$W" "$D" "$LOG_DIR"
  "$MKV" -r --progress=-same mkv "$DEV" "$T" "$W" > "$LOG" 2>&1
  IN=$(ls "$W"/*.mkv 2>/dev/null | head -1)
  if [ -z "$IN" ] || ! grep -q '1 titles saved' "$LOG"; then echo "RESULT: FAILED" >> "$LOG"; continue; fi
  d2j_finish "$IN" "$D/$NAME.mkv"
  [ -n "${RIP_JOB_DIR:-}" ] || rmdir "$W" 2>/dev/null
  echo "RESULT: OK $(du -h "$D/$NAME.mkv" | cut -f1) $("$FF/ffprobe" -v error -show_entries format=duration -of csv=p=0 "$D/$NAME.mkv")" >> "$LOG"
done
