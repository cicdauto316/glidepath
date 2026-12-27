#!/usr/bin/env python3
"""Builds Resources/AppIcon.icns from Resources/AppIcon-1024.png without macOS tools.

ICNS supports PNG payloads (icp4–icp6 for 16/32/64 px, ic07–ic14 for the Retina sizes), so the
icon can be assembled on any OS and committed to the repo. macOS reads this natively.
Run from the repo root:  python3 scripts/make_icns.py
"""

from __future__ import annotations

import io
import struct
from pathlib import Path

from PIL import Image

# (OSType, pixel size). ic11–ic14 are the @2x variants of the 16/32/128/256 slots.
CHUNKS = [
    (b"icp4", 16),
    (b"icp5", 32),
    (b"icp6", 64),
    (b"ic07", 128),
    (b"ic08", 256),
    (b"ic09", 512),
    (b"ic10", 1024),
    (b"ic11", 32),
    (b"ic12", 64),
    (b"ic13", 256),
    (b"ic14", 512),
]

# Tolerate one slightly different size per slot when validating with Pillow.
EXPECTED_DECODED = {16, 32, 64, 128, 256, 512, 1024}


def png_bytes(image: Image.Image, size: int) -> bytes:
    resized = image if image.size == (size, size) else image.resize((size, size), Image.LANCZOS)
    buffer = io.BytesIO()
    resized.save(buffer, format="PNG", optimize=True)
    return buffer.getvalue()


def build(master_path: Path, output_path: Path) -> int:
    master = Image.open(master_path).convert("RGBA")
    if master.size != (1024, 1024):
        raise SystemExit(f"expected a 1024x1024 master, got {master.size}")

    body = bytearray()
    for ostype, size in CHUNKS:
        payload = png_bytes(master, size)
        body += ostype + struct.pack(">I", 8 + len(payload)) + payload

    icns = b"icns" + struct.pack(">I", 8 + len(body)) + bytes(body)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(icns)
    return len(icns)


def verify(icns_path: Path) -> None:
    data = icns_path.read_bytes()
    if data[:4] != b"icns":
        raise SystemExit("not an ICNS file")
    declared = struct.unpack(">I", data[4:8])[0]
    if declared != len(data):
        raise SystemExit(f"length mismatch: header {declared}, file {len(data)}")
    offset = 8
    found = []
    while offset < len(data):
        ostype = data[offset:offset + 4]
        length = struct.unpack(">I", data[offset + 4:offset + 8])[0]
        if length < 8 or offset + length > len(data):
            raise SystemExit(f"bad chunk {ostype!r} at {offset} (length {length})")
        payload = data[offset + 8:offset + length]
        if payload[:8] != b"\x89PNG\r\n\x1a\n":
            raise SystemExit(f"chunk {ostype!r} is not a PNG payload")
        image = Image.open(io.BytesIO(payload))
        found.append((ostype.decode("ascii"), image.size[0]))
        offset += length
    if offset != len(data):
        raise SystemExit("trailing bytes after last chunk")
    sizes = {size for _, size in found}
    missing = EXPECTED_DECODED - sizes
    if missing:
        raise SystemExit(f"missing sizes: {sorted(missing)}")
    print("Verified chunks:", ", ".join(f"{name}={size}" for name, size in found))

    # Pillow's own ICNS reader is an independent check that the container parses.
    reopened = Image.open(icns_path)
    reopened.load()
    print(f"Pillow reads {icns_path.name}: {reopened.size} {reopened.mode} ({(icns_path.stat().st_size / 1024):.0f} KB)")


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    master = root / "Resources" / "AppIcon-1024.png"
    output = root / "Resources" / "AppIcon.icns"
    if not master.exists():
        raise SystemExit(f"missing {master}; run scripts/make_icon.py first")
    build(master, output)
    verify(output)


if __name__ == "__main__":
    main()
