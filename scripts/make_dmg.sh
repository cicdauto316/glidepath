#!/usr/bin/env bash
# Packages dist/Glidepath.app into dist/Glidepath-<version>.dmg (UDZO) with an /Applications symlink.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
VERSION="${GLIDEPATH_VERSION:-$(cat "$ROOT/VERSION" 2>/dev/null || echo 0.1.0)}"
APP="$ROOT/dist/Glidepath.app"
DMG="$ROOT/dist/Glidepath-$VERSION.dmg"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: make_dmg.sh must run on macOS." >&2
  exit 1
fi
if [[ ! -d "$APP" ]]; then
  echo "error: $APP not found. Run scripts/build_mac_app.sh first." >&2
  exit 1
fi

echo "==> Verifying signature"
codesign --verify --deep --strict "$APP"

echo "==> Staging disk image contents"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

echo "==> Creating $DMG"
rm -f "$DMG" "$DMG.sha256"
hdiutil create \
  -volname "Glidepath $VERSION" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  "$DMG" >/dev/null

echo "==> Checksums"
# Store the bare DMG filename so the checksum file verifies from inside dist/ on any machine.
(cd "$ROOT/dist" && shasum -a 256 "Glidepath-$VERSION.dmg" | tee "Glidepath-$VERSION.dmg.sha256")
echo "==> Done: $DMG"
echo "    Verify with: (cd \"$ROOT/dist\" && shasum -a 256 -c \"Glidepath-$VERSION.dmg.sha256\")"
