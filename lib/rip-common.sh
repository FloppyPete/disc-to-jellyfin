# shellcheck shell=bash
# Small helpers used by rip-and-replace.sh. Source after lib/config.sh.
#
#   rip_status STATE DRIVE NAME   write a one-line status file per drive
#   rip_step   MESSAGE            append a timestamped line to $LOG
#   rip_notify NAME STATE DRIVE DETAIL
#                                 run $RIP_NOTIFY_CMD (if set) with those four
#                                 arguments, e.g. a script that sends a message
#   rip_eject  DRIVE              eject an optical drive (dev:/dev/srN or /dev/srN)

rip_status() {
  local drive="${2##*/}"
  mkdir -p "$LOG_DIR"
  printf '%s %s %s\n' "$1" "$2" "$3" > "$LOG_DIR/.status.$drive"
}

rip_step() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "${LOG:-$LOG_DIR/rip.log}"
}

rip_notify() {
  [ -n "${RIP_NOTIFY_CMD:-}" ] || return 0
  "$RIP_NOTIFY_CMD" "$@" >/dev/null 2>&1 || true
}

rip_eject() {
  local dev="${1#dev:}"
  eject "$dev" >/dev/null 2>&1 || true
}
