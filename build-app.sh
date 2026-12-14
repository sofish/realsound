#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build_args=(-c release)
if [[ "${UNIVERSAL:-0}" == 1 ]]; then
  build_args+=(--arch arm64 --arch x86_64)
fi
swift build "${build_args[@]}"
BIN="$(swift build "${build_args[@]}" --show-bin-path)"
TEMP="$(mktemp -d .build/package.XXXXXXXX)"
trap 'rm -rf "$TEMP"' EXIT
APP="$TEMP/RealSound.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$TEMP/AppIcon.iconset"
cp "$BIN/RealSound" "$APP/Contents/MacOS/"
# SwiftPM's universal build can retain absolute paths to local object files.
xcrun strip -S -x "$APP/Contents/MacOS/RealSound"
if LC_ALL=C grep -aqE '/Users/|/private/var/folders/' "$APP/Contents/MacOS/RealSound"; then
  echo "Refusing to package a binary with local build paths." >&2
  exit 1
fi
cp Resources/Info.plist "$APP/Contents/"
cp LICENSE "$APP/Contents/Resources/"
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
identity="${CODESIGN_IDENTITY:--}"
if [[ "$identity" == "-" ]]; then
  codesign --force --sign - --timestamp=none "$APP"
else
  codesign --force --sign "$identity" --options runtime --timestamp "$APP"
fi
codesign --verify --strict --all-architectures "$APP"
if [[ -e RealSound.app ]]; then mv RealSound.app "$TEMP/previous.app"; fi
mv "$APP" RealSound.app
printf "Built %s/RealSound.app\n" "$PWD"
