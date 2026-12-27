#!/usr/bin/env bash
# One-shot remote build: sync to the Mac, build + sign the app (stable local identity by default,
# ad-hoc fallback), package a DMG, pull it back.
#
# Usage:
#   scripts/remote_build.sh <user@mac-host> [remote-dir]
#   GLIDEPATH_MAC_HOST=you@your-mac.local scripts/remote_build.sh
#
# Environment: GLIDEPATH_MAC_HOST, GLIDEPATH_REMOTE_DIR, GLIDEPATH_SSH_PORT, GLIDEPATH_SSH_KEY,
#              GLIDEPATH_VERSION (defaults to ./VERSION)
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

HOST="${1:-${GLIDEPATH_MAC_HOST:-}}"
if [[ -z "$HOST" ]]; then
  echo "usage: $0 <user@mac-host> [remote-dir]" >&2
  echo "   or: GLIDEPATH_MAC_HOST=you@your-mac.local $0" >&2
  exit 2
fi
REMOTE_DIR="${2:-${GLIDEPATH_REMOTE_DIR:-Projects/glidepath}}"
PORT="${GLIDEPATH_SSH_PORT:-22}"
VERSION="${GLIDEPATH_VERSION:-$(cat "$ROOT/VERSION" 2>/dev/null || echo 0.1.0)}"
if [[ "$REMOTE_DIR" == *"'"* ]]; then
  echo "error: remote dir must not contain single quotes" >&2
  exit 2
fi

run_ssh() {
  if [[ -n "${GLIDEPATH_SSH_KEY:-}" ]]; then
    ssh -p "$PORT" -i "$GLIDEPATH_SSH_KEY" "$HOST" "$@"
  else
    ssh -p "$PORT" "$HOST" "$@"
  fi
}

run_scp() {
  if [[ -n "${GLIDEPATH_SSH_KEY:-}" ]]; then
    scp -P "$PORT" -i "$GLIDEPATH_SSH_KEY" "$@"
  else
    scp -P "$PORT" "$@"
  fi
}

# 1. Sync
bash "$ROOT/scripts/sync_to_mac.sh" "$HOST" "$REMOTE_DIR"

# 2. Build app + DMG on the Mac
echo "==> Building on $HOST"
run_ssh "cd '$REMOTE_DIR' && bash scripts/build_mac_app.sh && bash scripts/make_dmg.sh"

# 3. Pull artifacts back
mkdir -p "$ROOT/dist"
echo "==> Downloading DMG"
run_scp "$HOST:$REMOTE_DIR/dist/Glidepath-$VERSION.dmg" "$ROOT/dist/"
run_scp "$HOST:$REMOTE_DIR/dist/Glidepath-$VERSION.dmg.sha256" "$ROOT/dist/"
echo "==> Done: dist/Glidepath-$VERSION.dmg"
