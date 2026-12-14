#!/bin/bash
# Generates a multi-resolution macOS .icns icon from Logo.png without altering its design, colors, or alpha channel.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${1:-$ROOT/Logo.png}"
OUTPUT="${2:-$ROOT/distribution/assets/SpeakFree.icns}"

if [ ! -f "$SOURCE" ]; then
    echo "SpeakFree icon generator: missing source logo at $SOURCE" >&2
    exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/speakfree-icon.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
ICONSET="$WORK_DIR/SpeakFree.iconset"
mkdir -p "$ICONSET" "$(dirname "$OUTPUT")"

resize() {
    local pixels="$1"
    local name="$2"
    sips -s format png -z "$pixels" "$pixels" "$SOURCE" --out "$ICONSET/$name" >/dev/null
}

resize 16   icon_16x16.png
resize 32   icon_16x16@2x.png
resize 32   icon_32x32.png
resize 64   icon_32x32@2x.png
resize 128  icon_128x128.png
resize 256  icon_128x128@2x.png
resize 256  icon_256x256.png
resize 512  icon_256x256@2x.png
resize 512  icon_512x512.png
resize 1024 icon_512x512@2x.png

iconutil -c icns "$ICONSET" -o "$OUTPUT"
