#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <source-1024-png> <output-icns>" >&2
    exit 1
fi

SRC_PNG="$1"
OUT_ICNS="$2"

if [[ ! -f "$SRC_PNG" ]]; then
    echo "Missing source PNG: $SRC_PNG" >&2
    exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
ICONSET_DIR="$WORK_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR" "$(dirname "$OUT_ICNS")"

resize_icon() {
    local px="$1"
    local filename="$2"
    sips -z "$px" "$px" "$SRC_PNG" --out "$ICONSET_DIR/$filename" >/dev/null
}

resize_icon 16 "icon_16x16.png"
resize_icon 32 "icon_16x16@2x.png"
resize_icon 32 "icon_32x32.png"
resize_icon 64 "icon_32x32@2x.png"
resize_icon 128 "icon_128x128.png"
resize_icon 256 "icon_128x128@2x.png"
resize_icon 256 "icon_256x256.png"
resize_icon 512 "icon_256x256@2x.png"
resize_icon 512 "icon_512x512.png"
cp "$SRC_PNG" "$ICONSET_DIR/icon_512x512@2x.png"

iconutil -c icns "$ICONSET_DIR" -o "$OUT_ICNS"
echo "[generate_icns] Created $OUT_ICNS"
