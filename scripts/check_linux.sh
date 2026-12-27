#!/usr/bin/env bash
# Everything that can be verified on Linux without a Mac:
#   1. Info.plist parses, icon + prebuilt ICNS are valid.
#   2. All shell scripts pass `bash -n`.
#   3. Every Swift file parses; GlidepathCore builds and its 80 XCTest cases pass.
#   4. Every macOS source file is type-checked by swiftc (Swift 5 language mode) against the type-level
#      Apple-framework stubs in scripts/linux_stubs. AppDelegate.swift is checked via a temporary copy with
#      @objc/#selector rewritten (those need the Objective-C runtime, which Linux lacks).
#
# The stubs model API shapes, not Apple's real implementations; they catch Swift type errors in OUR code.
# The real compile/link/run still happens on the Mac with Xcode 26 (see docs/QA_CHECKLIST.md).
# Usage: scripts/check_linux.sh      (override DOCKER=docker, SWIFT_IMAGE=swift:6.3.3-bookworm)
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
IMAGE="${SWIFT_IMAGE:-swift:6.3.3-bookworm}"
DOCKER="${DOCKER:-sudo docker}"

echo "==> Info.plist"
python3 - <<'PY'
import plistlib
with open("Resources/Info.plist", "rb") as fh:
    plist = plistlib.load(fh)
for key in ("CFBundleExecutable", "CFBundleIdentifier", "CFBundleShortVersionString", "LSMinimumSystemVersion",
            "LSUIElement", "NSMicrophoneUsageDescription", "NSCameraUsageDescription", "NSPrincipalClass"):
    assert key in plist, f"missing {key}"
assert plist["CFBundleIdentifier"] == "com.glidepath.app"
assert plist["LSUIElement"] is True
print("Info.plist OK:", plist["CFBundleIdentifier"], plist["CFBundleShortVersionString"], "min", plist["LSMinimumSystemVersion"])
PY

echo "==> Icon assets"
python3 - <<'PY'
from pathlib import Path
from PIL import Image
png = Image.open("Resources/AppIcon-1024.png")
assert png.size == (1024, 1024) and png.mode == "RGBA", (png.size, png.mode)
icns_path = Path("Resources/AppIcon.icns")
data = icns_path.read_bytes()
assert data[:4] == b"icns"
icns = Image.open(icns_path)
icns.load()
print("AppIcon-1024.png OK; AppIcon.icns OK:", icns.size, f"{len(data) // 1024} KB")
PY

echo "==> Shell syntax"
for script in scripts/*.sh; do
  bash -n "$script"
done
echo "All shell scripts parse."

echo "==> Preparing AppDelegate copy for Linux type-check (@objc / #selector -> stub Selector)"
CHECK_DIR="$(mktemp -d)"
trap 'rm -rf "$CHECK_DIR"' EXIT
python3 - "$CHECK_DIR" <<'PY'
import re, sys
from pathlib import Path
out = Path(sys.argv[1])
source = Path("Sources/Glidepath/App/AppDelegate.swift").read_text()
source = source.replace("@objc ", "")
source = re.sub(r'#selector\(([^)]*\(_:\))\)', lambda m: 'Selector("%s")' % m.group(1), source)
(out / "AppDelegate_linux.swift").write_text(source)
PY

echo "==> Swift parse + macOS type-check + core tests (Docker: $IMAGE)"
$DOCKER run --rm \
  -v "$ROOT:/workspace" \
  -v "$ROOT/scripts/linux_stubs:/linux_stubs:ro" \
  -v "$CHECK_DIR:/linuxcheck:ro" \
  -w /workspace "$IMAGE" bash -lc '
set -euo pipefail
mkdir -p /tmp/stubmods
emit() {
  name="$1"; shift
  if ! out=$(swiftc -swift-version 5 -emit-module -module-name "$name" -emit-module-path "/tmp/stubmods/$name.swiftmodule" -I /tmp/stubmods "$@" 2>&1); then
    echo "  stub module $name failed to compile:"; echo "$out" | grep -E "error:" | head -20; exit 1
  fi
}
emit CoreGraphics /linux_stubs/CoreGraphics.swift
emit CoreAudio /linux_stubs/CoreAudio.swift
emit AudioToolbox /linux_stubs/AudioToolbox.swift -I /tmp/stubmods
emit AppKit /linux_stubs/AppKit.swift -I /tmp/stubmods
emit ImageIO /linux_stubs/ImageIO.swift -I /tmp/stubmods
emit UniformTypeIdentifiers /linux_stubs/UniformTypeIdentifiers.swift
emit ScreenCaptureKit /linux_stubs/ScreenCaptureKit.swift -I /tmp/stubmods
emit ApplicationServices /linux_stubs/ApplicationServices.swift -I /tmp/stubmods
emit Combine /linux_stubs/Combine.swift
emit AVFoundation /linux_stubs/AVFoundation.swift -I /tmp/stubmods
emit Speech /linux_stubs/Speech.swift -I /tmp/stubmods
emit Carbon /linux_stubs/Carbon.swift -I /tmp/stubmods
emit Security /linux_stubs/Security.swift -I /tmp/stubmods
emit SwiftUI /linux_stubs/SwiftUI.swift -I /tmp/stubmods
echo "  - 14 stub modules compiled"

swift build --target GlidepathCore >/dev/null
echo "  - parsing every Swift source (Glidepath + GlidepathCore)"
swiftc -parse $(find Sources/Glidepath Sources/GlidepathCore -name "*.swift" | sort)

echo "  - type-checking all macOS target sources against the stubs"
FILES=$(find Sources/Glidepath -name "*.swift" ! -name "AppDelegate.swift" | sort)
if ! swiftc -swift-version 5 -typecheck -I /tmp/stubmods -I .build/debug/Modules $FILES /linuxcheck/AppDelegate_linux.swift > /tmp/typecheck.log 2>&1; then
  echo "  macOS type-check FAILED:"; grep -v "swift runtime\|swift-backtrace" /tmp/typecheck.log | head -80; exit 1
fi
COUNT=$(( $(echo "$FILES" | wc -w | tr -d " ") + 1 ))
echo "    $COUNT macOS Swift files type-check cleanly"
if grep -q "warning:" /tmp/typecheck.log; then
  echo "    warnings:"; grep "warning:" /tmp/typecheck.log | sed "s/^/      /" | head -20
fi

echo "  - GlidepathCore tests (swift test)"
if ! swift test > /tmp/swift-test.log 2>&1; then
  grep -E "error:|failed|Executed [0-9]+ tests" /tmp/swift-test.log | tail -30
  exit 1
fi
grep -E "Executed [0-9]+ tests" /tmp/swift-test.log | tail -1 | sed "s/^/    /"
'

echo "==> All Linux-side checks passed."
echo "    Real macOS compilation + TCC/mic/webcam QA still happen on the Mac (see docs/QA_CHECKLIST.md)."
