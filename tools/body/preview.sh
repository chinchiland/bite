#!/bin/bash
# Draws the body without a Mac, on Linux or WSL: the app's own mesh, rig, poses and ink through a
# small software rasterizer, into a PPM picture. What it takes: tools/body/Preview/main.swift.
#   tools/body/preview.sh out.ppm [key=value ...]
set -euo pipefail
cd "$(dirname "$0")/../.."
command -v swiftc >/dev/null || source tools/wsl-swift-env.sh
BIN="${TMPDIR:-/tmp}/bite-body-preview"
SOURCES="Shared/Model/Localization.swift Shared/Model/Goals.swift Shared/Model/BodyComposition.swift Bite/Services/BodyRig.swift Bite/Services/BodyMotion.swift Bite/Services/BodyInk.swift tools/body/Preview/main.swift"
if [ ! -x "$BIN" ] || [ -n "$(find $SOURCES -newer "$BIN")" ]; then
  swiftc -O -o "$BIN" $SOURCES
fi
out="$1"; shift
"$BIN" Bite/Resources/Body/body.bin "$out" "$@"
