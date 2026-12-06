#!/bin/bash
# Copy one title from a disc into the Jellyfin Movies folder.
#
# Usage: rip.sh "Title (Year)" [title_index] [device]
#   title_index  makemkvcon title number (default 0)
#   device       makemkvcon source, e.g. dev:/dev/sr0 (default disc:0)
#
# Output: $MOVIES_DIR/Title (Year)/Title (Year).mkv
# Log:    $LOG_DIR/Title (Year).log   (ends with "RESULT: OK ..." or "RESULT: FAILED")
#
# Optional: RIP_KEEP_LANG=eng keeps only that audio/subtitle language
# (default: keep every track).
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/config.sh
. "$SCRIPT_DIR/lib/config.sh"
# shellcheck source=lib/remux.sh
. "$SCRIPT_DIR/lib/remux.sh"

[ $# -ge 1 ] || { echo "usage: $0 \"Title (Year)\" [title_index] [device]" >&2; exit 64; }
NAME="$1"; T="${2:-0}"; DEV="${3:-disc:0}"
MKV="$MAKEMKV_BIN"; FF="$FFMPEG_DIR"
W="$RIPPING_DIR/$(echo "$NAME" | tr -cd '[:alnum:]')"
D="$MOVIES_DIR/$NAME"
LOG="$LOG_DIR/$NAME.log"
mkdir -p "$W" "$LOG_DIR"
"$MKV" -r --progress=-same mkv "$DEV" "$T" "$W" > "$LOG" 2>&1
IN=$(ls "$W"/*.mkv 2>/dev/null | head -1)
if [ -z "$IN" ] || ! grep -q '1 titles saved' "$LOG"; then echo "RESULT: FAILED" >> "$LOG"; exit 1; fi
mkdir -p "$D"
d2j_finish "$IN" "$D/$NAME.mkv"
rmdir "$W" 2>/dev/null
echo "RESULT: OK $(du -h "$D/$NAME.mkv" | cut -f1) $("$FF/ffprobe" -v error -show_entries format=duration -of csv=p=0 "$D/$NAME.mkv")" >> "$LOG"
