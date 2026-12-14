#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
BIN="$(swift build -c release --show-bin-path)"
TEMP="$(mktemp -d .build/package.XXXXXXXX)"
trap 'rm -rf "$TEMP"' EXIT
APP="$TEMP/RealSound.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$TEMP/AppIcon.iconset"
cp "$BIN/RealSound" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ $scale == 2 ]]; then suffix="@2x"; fi
    pixels=$((size * scale))
    sips -z "$pixels" "$pixels" Resources/AppIcon.png \
      --out "$TEMP/AppIcon.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
  done
done
iconutil -c icns "$TEMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign "${CODESIGN_IDENTITY:--}" --timestamp=none "$APP"
codesign --verify --strict "$APP"
if [[ -e RealSound.app ]]; then mv RealSound.app "$TEMP/previous.app"; fi
mv "$APP" RealSound.app
printf "Built %s/RealSound.app\n" "$PWD"
