#!/usr/bin/env bash
# Install the wg-home config puller (run by wg-home-config-puller.timer).
# Idempotent — safe to re-run.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
install -Dm755 "$SCRIPT_DIR/../configs/wg-home/wg-home-config-puller" \
  /usr/local/bin/wg-home-config-puller
echo "[wg-home-config-puller] installed /usr/local/bin/wg-home-config-puller"
