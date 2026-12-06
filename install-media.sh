#!/usr/bin/env bash
# Installs MakeMKV (snap) and Jellyfin (official repo) on Debian/Ubuntu.
# Run with: sudo bash install-media.sh
#
# Environment (optional):
#   LAN_CIDR                 allow this network (e.g. a /24 CIDR) to reach Jellyfin
#                            on port 8096 through ufw; blank skips the firewall rule
#   JELLYFIN_INSTALL_SHA256  expected sha256 of the official install script; when
#                            set, the download is verified against it
#   ASSUME_YES=1             do not pause to let you review the install script
#
# MakeMKV is third-party software with its own license; see makemkv.com.
set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/config.sh
. "$SCRIPT_DIR/lib/config.sh"
INSTALL_URL="https://repo.jellyfin.org/install-debuntu.sh"

echo "== MakeMKV (snap) =="
snap install makemkv
snap connect makemkv:optical-drive || true
snap connect makemkv:removable-media || true

echo "== Jellyfin (official repo) =="
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
curl -fsSL -o "$TMP/install-debuntu.sh" "$INSTALL_URL"
SUM="$(sha256sum "$TMP/install-debuntu.sh" | cut -d' ' -f1)"
echo "install script sha256: $SUM"
if [ -n "${JELLYFIN_INSTALL_SHA256:-}" ]; then
  [ "$SUM" = "$JELLYFIN_INSTALL_SHA256" ] || { echo "checksum mismatch, aborting" >&2; exit 1; }
elif [ "${ASSUME_YES:-0}" != 1 ]; then
  read -r -p "Review $TMP/install-debuntu.sh, then press Enter to run it (Ctrl-C to abort) "
fi
bash "$TMP/install-debuntu.sh"
systemctl enable --now jellyfin

if [ -n "${LAN_CIDR:-}" ]; then
  echo "== Firewall: allow Jellyfin from $LAN_CIDR only =="
  ufw allow from "$LAN_CIDR" to any port 8096 proto tcp comment 'Jellyfin LAN'
fi

echo "== Check =="
snap list makemkv
dpkg -l jellyfin jellyfin-server 'jellyfin-ffmpeg*' 2>/dev/null | grep ^ii || true
systemctl is-active jellyfin
ss -ltn | grep 8096 || echo "8096 not listening yet (give it ~30s)"
echo "Done. Open http://<this-machine>:8096 to finish setup, then add a Movies"
echo "library at $MOVIES_DIR and a TV Shows library at $TV_DIR."
