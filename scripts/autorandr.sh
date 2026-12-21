#!/usr/bin/env bash
# Deploy the autorandr.service drop-in: run the hotplug prompt script as the
# desktop user, and skip (not fail) the unit when X is not up yet.
# The user is the owner of this repo. Idempotent — safe to re-run.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
log() { echo "[autorandr] $*"; }

desktop_user="$(stat -c %U "$SCRIPT_DIR")"
desktop_home="$(getent passwd "$desktop_user" | cut -d: -f6)"
dest=/etc/systemd/system/autorandr.service.d/override.conf

install -d -m755 "$(dirname "$dest")"
sed -e "s|@USER@|$desktop_user|g" -e "s|@HOME@|$desktop_home|g" \
  "$SCRIPT_DIR/../configs/autorandr/override.conf.in" > "$dest"
chmod 644 "$dest"
systemctl daemon-reload
log "deployed $dest for $desktop_user"
