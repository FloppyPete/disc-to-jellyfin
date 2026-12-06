#!/bin/bash
# Staging TV re-copy: rip with rip-tv.sh into a staging tree, verify against
# the existing library file, then move the original to $REPLACED_DIR/<Show>/
# and the new file into the season folder. Use it when an already-copied
# episode needs to be redone (for example it has silent or wrong audio). Never overwrites a library file
# in place; never deletes; never leaves two files for the same episode in the
# season folder. If verification fails, the library file is left untouched.
#
# Usage (TV only):
#   rip-and-replace.sh --tv "Show (Year)" SEASON dev:/dev/srX idx:ep [idx:ep ...]
#
# Status lines are appended to $LOG_DIR/status.log. Set RIP_NOTIFY_CMD to a
# command (called with: NAME STATE DRIVE DETAIL) to be told when a job ends.
# The last finisher runs one Jellyfin refresh (deferred if another rip is
# still going).
#
# Optional old-file hash cache: $RIP_HASH_CACHE_DIR/SNNEMM.sha256 holds the
# video hash of the existing library file so it need not be re-read.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/config.sh
. "$SCRIPT_DIR/lib/config.sh"
LOGS="$LOG_DIR"
VERIFY="${RIP_VERIFY_SCRIPT:-$SCRIPT_DIR/verify-and-replace-tv.sh}"
STAGE_ROOT="${RIP_STAGE_ROOT:-$RIPPING_DIR/replace-stage}"
REPLACED_ROOT="$REPLACED_DIR"
HASH_CACHE_DIR="${RIP_HASH_CACHE_DIR:-$STATE_DIR/hashes}"

TV=0; ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --tv) TV=1;;
    *) ARGS+=("$1");;
  esac; shift
done
[ "$TV" = 1 ] || { echo "rip-and-replace.sh is TV-only; use --tv" >&2; exit 64; }
[ ${#ARGS[@]} -ge 4 ] || { echo "usage: rip-and-replace.sh --tv \"Show (Year)\" SEASON dev:/dev/srX idx:ep [idx:ep ...]" >&2; exit 64; }

NAME="${ARGS[0]}"; SEASON="${ARGS[1]}"; DRIVE="${ARGS[2]}"
mkdir -p "$LOGS"
# shellcheck source=lib/rip-common.sh
. "$SCRIPT_DIR/lib/rip-common.sh"
LOG="$LOGS/$NAME.log"
rip_status RUNNING "$DRIVE" "$NAME"
rip_step "rip start ($DRIVE) [replace-stage]"
finish() { # status detail
  # Serialize status.log / .status writes when two drives share a show name.
  local lock="${RIP_REPLACE_LOCK:-/tmp/rip-and-replace.lock}"
  (
    flock -w 60 9 || true
    echo "$(date '+%Y-%m-%d %H:%M') $1 $NAME $2" >> "$LOGS/status.log"
    rip_status "$1" "$DRIVE" "$NAME"
    if [ "$1" = FAILED ]; then printf '%s FAILED %s %s\n' "$(date '+%Y-%m-%d %H:%M')" "$NAME" "$2" > "$LOGS/ALERT-$NAME.txt"; fi
  ) 9>"$lock"
  rip_notify "$NAME" "$1" "$DRIVE" "$2"
}
abort() {
  [ -z "${JOB:-}" ] || rmdir "$JOB" 2>/dev/null || true
  rip_step "cleanup: $1"
  finish FAILED "$1"
  rip_eject "$DRIVE"
  exit 1
}
START=$(date +%s)
STALL="${RIP_STALL_SECS:-600}"; POLL="${RIP_POLL_SECS:-15}"; RERR="${RIP_READERR_MAX:-25}"
RIPDIR="${RIP_RIPPING_DIR:-$RIPPING_DIR}"
mkdir -p "$RIPDIR" || abort "cannot create ripping directory"
JOB=$(mktemp -d "$RIPDIR/${DRIVE##*/}.XXXXXX") || abort "cannot create job directory"
CONTROL=$(mktemp -d "${RIP_TMP:-/tmp}/rip-phase.XXXXXX") || abort "cannot create job control directory"
export RIP_JOB_DIR="$JOB" RIP_PHASE_FILE="$CONTROL/phase" RIP_JOB_CONTROL="$CONTROL"
# Staging destination so rip-tv.sh never writes into the library
# until verify-and-replace-tv.sh moves a verified file in.
export RIP_TV_DIR="$STAGE_ROOT/TV"
mkdir -p "$RIP_TV_DIR" || abort "cannot create staging tree"
printf 'rip\n' > "$RIP_PHASE_FILE"

setsid "${RIP_TV_SCRIPT:-$SCRIPT_DIR/rip-tv.sh}" "${ARGS[@]}" &
RPID=$!; KILLED=""; LASTSZ=-1; LASTCHG=$(date +%s); LASTPHASE=""; PHASESTART=$LASTCHG
sz() { du -sb "$JOB" 2>/dev/null | awk '{print $1+0}'; }
while kill -0 "$RPID" 2>/dev/null; do
  sleep "$POLL"; kill -0 "$RPID" 2>/dev/null || break
  NOW=$(date +%s); CUR=$(sz); PHASE=$(cat "$RIP_PHASE_FILE" 2>/dev/null || echo rip)
  if [ "$PHASE" = scan ] && [ -n "$(find "$JOB" -maxdepth 1 -name '*.mkv' -print -quit)" ]; then PHASE=rip; fi
  if [ "$PHASE" != "$LASTPHASE" ]; then
    LASTPHASE=$PHASE; PHASESTART=$NOW; LASTCHG=$NOW; LASTSZ=$CUR
  fi
  if [ "$CUR" != "$LASTSZ" ]; then LASTSZ=$CUR; LASTCHG=$NOW; fi
  if [ -f "$CONTROL/makemkv.log" ]; then
    NERR=$(grep -ciE "read error|scsi error|error .*reading|failed to read" "$CONTROL/makemkv.log" || true)
  else
    NERR=$(cat "$LOGS/$NAME"*.log 2>/dev/null | grep -ciE "read error|scsi error|error .*reading|failed to read" || true)
  fi
  if [ "${NERR:-0}" -ge "$RERR" ]; then KILLED="read errors ($NERR)"
  elif [ "$PHASE" = scan ]; then
    [ $((NOW-PHASESTART)) -lt "${RIP_SCAN_TIMEOUT:-600}" ] || KILLED="opening scan timed out"
  elif [ "$PHASE" = remux ] || [ "$PHASE" = move ]; then
    [ $((NOW-PHASESTART)) -lt "${RIP_REMUX_TIMEOUT:-7200}" ] || KILLED="$PHASE timed out"
  elif [ $((NOW-LASTCHG)) -ge "$STALL" ]; then KILLED="stalled (no output growth for ${STALL}s)"
  fi
  if [ -n "$KILLED" ]; then
    kill -TERM -- -"$RPID" 2>/dev/null; sleep 5; kill -KILL -- -"$RPID" 2>/dev/null; break
  fi
done
wait "$RPID" 2>/dev/null; RIP_RC=$?
rm -f "$CONTROL/phase" "$CONTROL/phase.tmp" "$CONTROL/makemkv.log"
rmdir "$CONTROL" 2>/dev/null || true
rmdir "$JOB" 2>/dev/null || true
rip_step "rip end (rc=$RIP_RC); staging complete (library not yet touched)"

STATUS=OK; DETAIL=""
S=$(printf '%02d' "$SEASON")
LIB_SEASON="$TV_DIR/$NAME/Season $S"
STAGE_SEASON="$RIP_TV_DIR/$NAME/Season $S"
REPLACED_DIR="$REPLACED_ROOT/$NAME"
mkdir -p "$REPLACED_DIR"

for P in "${ARGS[@]:3}"; do
  EP="${P##*:}"; if [[ "$EP" == *-* ]]; then E=$(printf '%02d-E%02d' "${EP%-*}" "${EP#*-}"); else E=$(printf '%02d' "$EP"); fi
  L="$LOGS/$NAME - S${S}E${E}.log"
  STAGED="$STAGE_SEASON/$NAME - S${S}E${E}.mkv"
  LIBRARY="$LIB_SEASON/$NAME - S${S}E${E}.mkv"
  if [ "$(stat -c %Y "$L" 2>/dev/null || echo 0)" -ge "$START" ] && grep '^RESULT:' "$L" | tail -n1 | grep -q '^RESULT: OK' && [ -s "$STAGED" ]; then
    rip_step "verify-and-replace start S${S}E${E}"
    CACHE=""
    [ -s "$HASH_CACHE_DIR/S${S}E${E}.sha256" ] && CACHE="$HASH_CACHE_DIR/S${S}E${E}.sha256"
    if RIP_HASH_CACHE="$CACHE" "$VERIFY" --new "$STAGED" --old "$LIBRARY" --replaced-dir "$REPLACED_DIR" >> "$L" 2>&1; then
      echo "RESULT: REPLACED" >> "$L"
      DETAIL+="E${E}:ok "
      rip_step "verify-and-replace end S${S}E${E} OK"
    else
      STATUS=FAILED
      DETAIL+="E${E}:VERIFY-FAILED "
      rip_step "verify-and-replace end S${S}E${E} FAILED (library file left in place)"
    fi
  else
    STATUS=FAILED; DETAIL+="E${E}:FAILED "
  fi
done

if [ "$RIP_RC" -ne 0 ]; then STATUS=FAILED; DETAIL="worker exit $RIP_RC | $DETAIL"; fi
if [ -n "$KILLED" ]; then STATUS=FAILED; DETAIL="killed: $KILLED | $DETAIL"; fi
finish "$STATUS" "$DETAIL"
rip_eject "$DRIVE"
# Last finisher refreshes even after failure, so deferred refreshes are not lost.
# Defer only when a *different* rip is actually running. Do not treat this
# script, an empty flock lockfile, or a broad rip.sh regex as "other rip".
other_pids=""
if pgrep -x makemkvcon >/dev/null; then
  other_pids="$other_pids makemkvcon:$(pgrep -x makemkvcon | tr '\n' ',') "
fi
while read -r pid; do
  [ -n "$pid" ] || continue
  [ "$pid" = "$$" ] && continue
  other_pids="$other_pids $pid"
done < <(pgrep -f '[/](rip-tv|rip-and-replace)\.sh( |$)' || true)
if [ -n "$other_pids" ]; then
  rip_step "rescan deferred (other rip running:$other_pids)"
else
  rip_step "rescan start"
  if "$SCRIPT_DIR/jellyfin-rescan.sh" refresh >/dev/null 2>&1; then
    rip_step "rescan started"
  else
    rip_step "rescan FAILED"
  fi
fi
[ "$STATUS" = OK ]
