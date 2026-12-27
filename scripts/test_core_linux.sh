#!/usr/bin/env bash
# Runs the GlidepathCore unit tests on Linux inside Docker (no Mac required).
# Override with DOCKER=docker if your user is in the docker group.
set -euo pipefail

cd "$(dirname "$0")/.."
IMAGE="${SWIFT_IMAGE:-swift:6.3.3-bookworm}"
DOCKER="${DOCKER:-sudo docker}"

$DOCKER run --rm \
  -v "$(pwd):/workspace" \
  -w /workspace \
  "$IMAGE" \
  swift test
