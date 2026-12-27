#!/usr/bin/env bash
# Builds dist/Glidepath.app on macOS (Apple Silicon, macOS 26+, Xcode 26 / Swift 6 toolchain).
# Signs the bundle with a stable local "Glidepath Local Code Signing" identity (auto-created in a
# dedicated keychain on first use) so TCC permissions survive rebuilds, then verifies the signature.
# GLIDEPATH_ADHOC=1 or GLIDEPATH_SIGN_IDENTITY=- forces ad-hoc signing; GLIDEPATH_SIGN_IDENTITY=<name>
# selects another installed identity (e.g. a Developer ID).
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP_NAME="Glidepath"
CONFIG="${CONFIG:-release}"
VERSION="${GLIDEPATH_VERSION:-$(cat "$ROOT/VERSION" 2>/dev/null || echo 0.1.0)}"
BUILD_NUMBER="${GLIDEPATH_BUILD:-1}"
if [[ -z "${GLIDEPATH_BUILD:-}" ]]; then
  COUNT="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || true)"
  if [[ -n "$COUNT" && "$COUNT" -gt 0 ]]; then BUILD_NUMBER="$COUNT"; fi
fi
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: build_mac_app.sh must run on macOS (it assembles a .app bundle and signs it)." >&2
  exit 1
fi
if [[ "$(uname -m)" != "arm64" ]]; then
  echo "warning: building on $(uname -m); release DMGs target Apple Silicon (arm64)." >&2
fi

echo "==> Host"
sw_vers 2>/dev/null || true
echo "==> Swift toolchain"
swift --version

# SDK selection. Full Xcode ships SwiftUI's macro plugins (needed for SDK 27+). With only the Command Line Tools
# installed, SDK 27's SwiftUI declares @State as a macro whose plugin (SwiftUIMacros) is missing, so prefer an
# installed 26.x SDK in that case. Override explicitly with GLIDEPATH_SDK=/path/to/MacOSX.sdk.
SDK_PATH="${GLIDEPATH_SDK:-}"
SDK_NOTE=""
if [[ -z "$SDK_PATH" && "$(xcode-select -p 2>/dev/null || true)" == *CommandLineTools* ]]; then
  for candidate in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
    if [[ -d "$candidate" ]]; then
      SDK_PATH="$candidate"
      SDK_NOTE=" [Command Line Tools detected: using SDK 26.x so SwiftUI's @State works without Xcode's SwiftUIMacros plugin]"
      break
    fi
  done
fi
SDK_ARGS=()
if [[ -n "$SDK_PATH" ]]; then
  SDK_ARGS=(--sdk "$SDK_PATH")
fi
SDK_VERSION=""
if [[ -n "$SDK_PATH" && -f "$SDK_PATH/SDKSettings.plist" ]]; then
  SDK_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :Version' "$SDK_PATH/SDKSettings.plist" 2>/dev/null || true)"
fi
if [[ -z "$SDK_VERSION" ]]; then
  SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo unknown)"
fi
echo "==> macOS SDK: $SDK_VERSION${SDK_PATH:+ ($SDK_PATH)}$SDK_NOTE"
if [[ "$SDK_VERSION" != 26.* && "$SDK_VERSION" != 27.* && "$SDK_VERSION" != 2[89].* && "$SDK_VERSION" != 3* ]]; then
  echo "warning: Glidepath targets macOS 26.0 (SpeechAnalyzer / SpeechTranscriber). If the build fails," >&2
  echo "         install Xcode 26 and select it: sudo xcode-select -s /Applications/Xcode.app" >&2
fi

echo "==> Building $APP_NAME ($CONFIG, product Glidepath)"
swift build -c "$CONFIG" --product "$APP_NAME" ${SDK_ARGS[@]+"${SDK_ARGS[@]}"}
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN="$BIN_DIR/$APP_NAME"
if [[ ! -x "$BIN" ]]; then
  echo "error: executable not found at $BIN" >&2
  exit 1
fi

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :NSHumanReadableCopyright Glidepath $VERSION — an independent native macOS computer-use agent. Not affiliated with OpenAI." "$APP/Contents/Info.plist"

# Icon: the PNG-payload ICNS is generated on any OS by scripts/make_icns.py and committed, so the
# build does not depend on iconutil. If it is missing but the 1024px master is present, render it here.
ICON_ICNS="$ROOT/Resources/AppIcon.icns"
ICON_SRC="$ROOT/Resources/AppIcon-1024.png"
if [[ -f "$ICON_ICNS" ]]; then
  echo "==> Copying AppIcon.icns"
  cp "$ICON_ICNS" "$APP/Contents/Resources/AppIcon.icns"
elif [[ -f "$ICON_SRC" ]]; then
  echo "==> Rendering AppIcon.icns from AppIcon-1024.png"
  TMP_ICON="$(mktemp -d)"
  ICONSET="$TMP_ICON/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$TMP_ICON"
else
  echo "warning: no AppIcon.icns or AppIcon-1024.png found; building without an icon." >&2
fi
if [[ -f "$ROOT/Resources/AppIcon-256.png" ]]; then
  cp "$ROOT/Resources/AppIcon-256.png" "$APP/Contents/Resources/AppIcon-256.png"
fi

echo "==> Code signing"
# Sign with a stable local identity so macOS TCC permissions (Microphone, Accessibility,
# Screen Recording, Camera) survive rebuilds. Ad-hoc signatures are pinned to each build's
# cdhash, so every rebuild looks like a brand-new app to TCC even if the CDHash changes only
# because of a one-line edit. Set GLIDEPATH_ADHOC=1 or GLIDEPATH_SIGN_IDENTITY=- to force
# ad-hoc signing (e.g. to test ad-hoc behavior). A Developer ID name can be passed via
# GLIDEPATH_SIGN_IDENTITY if one is installed instead.
SIGN_IDENTITY="${GLIDEPATH_SIGN_IDENTITY:-Glidepath Local Code Signing}"
LOCAL_KEYCHAIN="${GLIDEPATH_KEYCHAIN:-$HOME/Library/Keychains/glidepath-signing.keychain-db}"
SIGN_KEYCHAIN_ARGS=()
if [[ "${GLIDEPATH_ADHOC:-0}" == "1" || "$SIGN_IDENTITY" == "-" ]]; then
  echo "    Using ad-hoc signing (TCC permissions will need re-granting after every rebuild)."
  SIGN_IDENTITY="-"
elif [[ -z "${GLIDEPATH_SIGN_IDENTITY:-}" ]]; then
  # Default local identity: create/open the dedicated signing keychain (works over SSH, where the
  # login keychain is locked) and sign with it.
  if bash "$ROOT/scripts/create_signing_cert.sh"; then
    SIGN_KEYCHAIN_ARGS=(--keychain "$LOCAL_KEYCHAIN")
  else
    echo "warning: could not create local signing identity; falling back to ad-hoc signing." >&2
    SIGN_IDENTITY="-"
  fi
else
  # Caller selected a specific identity (for example a Developer ID in the login keychain).
  if ! security find-identity -p codesigning 2>/dev/null | grep -qF "$SIGN_IDENTITY" \
    && ! security find-identity -p codesigning "$LOCAL_KEYCHAIN" 2>/dev/null | grep -qF "$SIGN_IDENTITY"; then
    echo "warning: signing identity '$SIGN_IDENTITY' not found in keychains; falling back to ad-hoc signing." >&2
    SIGN_IDENTITY="-"
  fi
fi

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - --timestamp=none --identifier com.glidepath.app "$APP"
else
  echo "    Identity: $SIGN_IDENTITY"
  codesign --force --deep --sign "$SIGN_IDENTITY" --timestamp=none --identifier com.glidepath.app \
    ${SIGN_KEYCHAIN_ARGS[@]+"${SIGN_KEYCHAIN_ARGS[@]}"} "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "    $(codesign -d -r - "$APP" 2>&1 | grep '^designated =>' | head -1)"

echo "==> Done: $APP (version $VERSION, build $BUILD_NUMBER)"
echo "    First launch: open \"$APP\"   (or right-click → Open to get past Gatekeeper)"
