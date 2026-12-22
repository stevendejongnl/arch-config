#!/usr/bin/env bash
# Deploy the managed policy for the Chromium Web Store extension.
# Chromium reads /etc/chromium/policies/managed; check with chrome://policy.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "[chromium-web-store] deploying managed policy..."
install -Dm644 "$SCRIPT_DIR/../configs/chromium-web-store/chromium-web-store.json" \
  /etc/chromium/policies/managed/chromium-web-store.json

echo "[chromium-web-store] done - restart Chromium and check chrome://policy"
