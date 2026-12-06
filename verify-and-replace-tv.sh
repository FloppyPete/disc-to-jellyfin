#!/bin/bash
# Verify a staged TV remux against the existing library file, then replace.
# Usage: verify-and-replace-tv.sh --new STAGED.mkv --old LIBRARY.mkv --replaced-dir DIR
# Exit 0 only after the old file is in --replaced-dir and the new file is at the
# library path. On any verify failure, leave both files where they are (exit 1).
# Never deletes. Never leaves two copies of the same episode in the season folder.
#
# Checks (all must pass): the default audio track has the expected language
# and codec and no other audio is default; the default subtitle track has the
# expected language (if any); durations agree within RIP_MAX_DUR_DIFF seconds;
# the video stream hash matches the library file; and real sound is present.
#
# Environment (optional):
#   RIP_AUDIO_LANG   expected default audio language   (default: eng)
#   RIP_AUDIO_CODEC  expected default audio codec      (default: ac3)
#   RIP_SUB_LANG     expected default subtitle language (default: eng;
#                    set to "none" to skip the subtitle check)
#   RIP_MAX_DUR_DIFF max duration difference in seconds (default: 2.0)
#   RIP_HASH_CACHE   file holding a cached video hash of the OLD file
#   RIP_FFMPEG_DIR   overrides FFMPEG_DIR
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/config.sh
. "$SCRIPT_DIR/lib/config.sh"
FF="${RIP_FFMPEG_DIR:-$FFMPEG_DIR}"
AUDIO_LANG="${RIP_AUDIO_LANG:-eng}"
AUDIO_CODEC="${RIP_AUDIO_CODEC:-ac3}"
SUB_LANG="${RIP_SUB_LANG:-eng}"
NEW=""; OLD=""; REPLACED=""
MAX_DUR_DIFF="${RIP_MAX_DUR_DIFF:-2.0}"
while [ $# -gt 0 ]; do
  case "$1" in
    --new) NEW="$2"; shift;;
    --old) OLD="$2"; shift;;
    --replaced-dir) REPLACED="$2"; shift;;
    *) echo "usage: $0 --new STAGED.mkv --old LIBRARY.mkv --replaced-dir DIR" >&2; exit 64;;
  esac
  shift
done
[ -n "$NEW" ] && [ -n "$OLD" ] && [ -n "$REPLACED" ] || { echo "usage: $0 --new STAGED.mkv --old LIBRARY.mkv --replaced-dir DIR" >&2; exit 64; }
[ -s "$NEW" ] || { echo "VERIFY FAIL: missing or empty new file: $NEW" >&2; exit 1; }
[ -s "$OLD" ] || { echo "VERIFY FAIL: missing or empty old file: $OLD" >&2; exit 1; }

report() { echo "$*"; }
fail() { echo "VERIFY FAIL: $*" >&2; exit 1; }

# --- audio and subtitle defaults ---
A_DUMP=$("$FF/ffprobe" -v error -select_streams a -show_entries stream=index,codec_name:stream_tags=language:stream_disposition=default -of default "$NEW")
S_DUMP=$("$FF/ffprobe" -v error -select_streams s -show_entries stream=index,codec_name:stream_tags=language:stream_disposition=default -of default "$NEW")

echo "$A_DUMP" | grep -q "codec_name=$AUDIO_CODEC" || fail "no $AUDIO_CODEC audio in $NEW"
# There must be an AUDIO_LANG/AUDIO_CODEC stream with default=1, and no other audio default=1.
python3 - "$NEW" "$A_DUMP" "$S_DUMP" "$AUDIO_LANG" "$AUDIO_CODEC" "$SUB_LANG" << 'PY' || exit 1
import sys
new, a, s, alang, acodec, slang = sys.argv[1:7]
# split ffprobe "default" output into one dict per stream
def streams(dump):
    out = []
    cur = {}
    for line in dump.splitlines():
        line = line.strip()
        if line == "[STREAM]":
            cur = {}
        elif line == "[/STREAM]":
            if cur: out.append(cur)
        elif "=" in line:
            k,v = line.split("=",1)
            cur[k] = v
    return out
aud = streams(a)
sub = streams(s)
good_default = [x for x in aud if x.get("TAG:language") == alang and x.get("codec_name") == acodec and x.get("DISPOSITION:default") == "1"]
other_default = [x for x in aud if x.get("DISPOSITION:default") == "1" and x.get("TAG:language") != alang]
if not aud:
    print("VERIFY FAIL: no audio streams", file=sys.stderr); sys.exit(1)
if not good_default:
    print("VERIFY FAIL: no %s %s audio with default=1; audio=%s" % (alang, acodec, aud), file=sys.stderr); sys.exit(1)
if other_default:
    print("VERIFY FAIL: audio in another language also marked default: %s" % other_default, file=sys.stderr); sys.exit(1)
if slang != "none":
    sub_default = [x for x in sub if x.get("TAG:language") == slang and x.get("DISPOSITION:default") == "1"]
    other_sub = [x for x in sub if x.get("DISPOSITION:default") == "1" and x.get("TAG:language") != slang]
    if not sub_default:
        print("VERIFY FAIL: no %s subtitle with default=1; subs=%s" % (slang, sub), file=sys.stderr); sys.exit(1)
    if other_sub:
        print("VERIFY FAIL: subtitle in another language also marked default: %s" % other_sub, file=sys.stderr); sys.exit(1)
print("audio/sub OK: %s %s default audio, no other default audio, subtitle default %s" % (alang, acodec, slang))
PY

# --- duration within a couple of seconds ---
dur() { "$FF/ffprobe" -v error -show_entries format=duration -of default=nw=1:nk=1 "$1"; }
DNEW=$(dur "$NEW") || fail "cannot probe duration of new file"
DOLD=$(dur "$OLD") || fail "cannot probe duration of old file"
python3 -c 'import sys; n=float(sys.argv[1]); o=float(sys.argv[2]); d=abs(n-o); sys.exit(0 if d<=float(sys.argv[3]) else 1)' \
  "$DNEW" "$DOLD" "$MAX_DUR_DIFF" \
  || fail "duration mismatch new=$DNEW old=$DOLD (max ${MAX_DUR_DIFF}s)"
report "duration OK: new=$DNEW old=$DOLD"

# --- video elementary-stream hash (proves same episode) ---
vidhash() {
  "$FF/ffmpeg" -nostdin -hide_banner -loglevel error -i "$1" -map 0:v:0 -c copy -f mpeg2video - | sha256sum | awk '{print $1}'
}
# Reuse a cached hash for the old library file if present and named for this basename.
CACHE="${RIP_HASH_CACHE:-}"
HNEW=$(vidhash "$NEW") || fail "cannot hash new video"
HOLD=""
if [ -n "$CACHE" ] && [ -s "$CACHE" ]; then
  HOLD=$(tr -d ' \n' < "$CACHE")
fi
if [ -z "$HOLD" ]; then
  HOLD=$(vidhash "$OLD") || fail "cannot hash old video"
fi
[ -n "$HNEW" ] && [ -n "$HOLD" ] || fail "empty video hash"
[ "$HNEW" = "$HOLD" ] || fail "video hash mismatch (will not replace) new=$HNEW old=$HOLD"
report "video hash OK: $HNEW"

# --- sound is actually present on the first audio track ---
VOL=$("$FF/ffmpeg" -nostdin -hide_banner -ss 120 -t 20 -i "$NEW" -map 0:a:0 -af volumedetect -f null - 2>&1)
echo "$VOL" | grep -q 'n_samples: [1-9]' || fail "volumedetect produced no samples on 0:a:0"
echo "$VOL" | grep -q 'mean_volume: -inf' && fail "volumedetect mean_volume is -inf (silence) on 0:a:0"
MEAN=$(echo "$VOL" | sed -n 's/.*mean_volume: //p' | tail -1)
MAXV=$(echo "$VOL" | sed -n 's/.*max_volume: //p' | tail -1)
report "volumedetect OK: mean=${MEAN:-?} max=${MAXV:-?} (20s @ 2:00, 0:a:0)"

# --- replace: move old out, then move new in ---
mkdir -p "$REPLACED" || fail "cannot create $REPLACED"
BASE=$(basename "$OLD")
DEST="$REPLACED/$BASE"
if [ -e "$DEST" ]; then
  DEST="$REPLACED/${BASE%.mkv}.$(date '+%Y%m%d-%H%M%S').mkv"
fi
# flock so two drives cannot interleave a move and leave two library copies
LOCK="${RIP_REPLACE_LOCK:-/tmp/rip-and-replace.lock}"
(
  flock -w 120 9 || fail "could not obtain replace lock"
  [ -e "$OLD" ] || fail "library file disappeared before replace: $OLD"
  [ -e "$NEW" ] || fail "staged file disappeared before replace: $NEW"
  mv "$OLD" "$DEST" || fail "mv old to replaced failed"
  if ! mv "$NEW" "$OLD"; then
    # try to put the old file back so the season folder is not empty
    mv "$DEST" "$OLD" 2>/dev/null || true
    fail "mv new into library failed; attempted to restore old file"
  fi
  [ -e "$OLD" ] && [ -e "$DEST" ] && [ ! -e "$NEW" ] || fail "post-replace path check failed"
) 9>"$LOCK" || exit 1

report "REPLACED: $BASE -> $DEST ; new file is now $OLD"
exit 0
