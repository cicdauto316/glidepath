#!/usr/bin/env bash
# Syncs this repository from the Pi to your Mac over SSH (excluding build products).
#
# Usage:
#   scripts/sync_to_mac.sh <user@mac-host> [remote-dir]
#   GLIDEPATH_MAC_HOST=you@your-mac.local scripts/sync_to_mac.sh
#
# Environment:
#   GLIDEPATH_MAC_HOST   default SSH destination (user@host or a ~/.ssh/config alias)
#   GLIDEPATH_REMOTE_DIR default remote directory (default: Projects/glidepath under $HOME)
#   GLIDEPATH_SSH_PORT   SSH port (default: 22)
#   GLIDEPATH_SSH_KEY    optional identity file (-i)
set -euo pipefail

cd "$(dirname "$0")/.."

HOST="${1:-${GLIDEPATH_MAC_HOST:-}}"
if [[ -z "$HOST" ]]; then
  echo "usage: $0 <user@mac-host> [remote-dir]" >&2
  echo "   or: GLIDEPATH_MAC_HOST=you@your-mac.local $0" >&2
  exit 2
fi
REMOTE_DIR="${2:-${GLIDEPATH_REMOTE_DIR:-Projects/glidepath}}"
PORT="${GLIDEPATH_SSH_PORT:-22}"

SSH_SPEC="ssh -p $PORT"
if [[ -n "${GLIDEPATH_SSH_KEY:-}" ]]; then
  SSH_SPEC="$SSH_SPEC -i $GLIDEPATH_SSH_KEY"
fi

echo "==> Syncing $(pwd)/ → $HOST:$REMOTE_DIR/"
rsync -az --delete \
  --exclude '.git/' \
  --exclude '.build/' \
  --exclude '.swiftpm/' \
  --exclude 'dist/' \
  --exclude '.DS_Store' \
  -e "$SSH_SPEC" \
  "$(pwd)/" "$HOST:$REMOTE_DIR/"
echo "==> Synced."
echo "    Next, on the Mac:  cd \"\$HOME/$REMOTE_DIR\" && bash scripts/build_mac_app.sh && bash scripts/make_dmg.sh"
