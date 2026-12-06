# shellcheck shell=bash
# Shared configuration loader. Source this from the scripts; do not run it.
#
# Precedence (highest first):
#   1. non-empty environment variables set when you run a script
#   2. non-empty values in the config file (default: ./disc-to-jellyfin.conf,
#      or the file named by D2J_CONFIG)
#   3. the built-in defaults below
#
# The config file is plain shell (KEY=value lines). Keep it private and
# never commit it; only the .example file belongs in version control.

D2J_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
D2J_VARS="MEDIA_ROOT MOVIES_DIR TV_DIR RIPPING_DIR REPLACED_DIR STATE_DIR LOG_DIR \
MAKEMKV_BIN FFMPEG_DIR JF_URL JELLYFIN_ENV_FILE LAN_CIDR"

# remember anything the caller exported
for _v in $D2J_VARS; do printf -v "_env_$_v" '%s' "${!_v-}"; done

D2J_CONFIG="${D2J_CONFIG:-$D2J_ROOT/disc-to-jellyfin.conf}"
if [ -r "$D2J_CONFIG" ]; then
  # shellcheck disable=SC1090
  . "$D2J_CONFIG"
fi

# a non-empty environment value beats the config file
for _v in $D2J_VARS; do
  _e="_env_$_v"
  [ -z "${!_e}" ] || printf -v "$_v" '%s' "${!_e}"
done
unset _v _e

# defaults (also used when a value is left blank)
: "${MEDIA_ROOT:=/srv/media}"
: "${MOVIES_DIR:=$MEDIA_ROOT/Movies}"
: "${TV_DIR:=$MEDIA_ROOT/TV}"
: "${RIPPING_DIR:=$MEDIA_ROOT/.ripping}"
: "${REPLACED_DIR:=$MEDIA_ROOT/.replaced}"
: "${STATE_DIR:=${XDG_STATE_HOME:-$HOME/.local/state}/disc-to-jellyfin}"
: "${LOG_DIR:=$STATE_DIR/logs}"
: "${MAKEMKV_BIN:=$(command -v makemkvcon || echo /usr/bin/makemkvcon)}"
: "${FFMPEG_DIR:=/usr/lib/jellyfin-ffmpeg}"
: "${JF_URL:=http://localhost:8096}"
: "${JELLYFIN_ENV_FILE:=$D2J_ROOT/jellyfin.env}"
export MEDIA_ROOT MOVIES_DIR TV_DIR RIPPING_DIR REPLACED_DIR STATE_DIR LOG_DIR \
  MAKEMKV_BIN FFMPEG_DIR JF_URL JELLYFIN_ENV_FILE
