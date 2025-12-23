#!/bin/bash

# Build RealSound as macOS App Bundle

set -e

# Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo -e "${BLUE}Building RealSound...${NC}"

# Build the executable
swift build -c release

# Create app bundle structure
APP_NAME="RealSound"
BUILD_DIR=".build/release"
APP_BUNDLE="${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo -e "${BLUE}Creating app bundle structure...${NC}"

# Remove old app bundle if exists
rm -rf "${APP_BUNDLE}"

# Create directories
mkdir -p "${MACOS_DIR}"
mkdir -p "${RESOURCES_DIR}"

# Copy executable
cp "${BUILD_DIR}/${APP_NAME}" "${MACOS_DIR}/"

# Copy Resources (Assets and Icon)
if [ -d "Sources/VolumeControl/Assets.xcassets" ]; then
  cp -r "Sources/VolumeControl/Assets.xcassets" "${RESOURCES_DIR}/"
fi

# Create icns icon from png in Assets
ICON_SRC="Sources/VolumeControl/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
if [ -f "$ICON_SRC" ]; then
  ICON_SET="/tmp/AppIcon-$$.iconset"
  mkdir -p "$ICON_SET"

  # Create different sizes for iconutil
  sips -z 16 16 "$ICON_SRC" --out "$ICON_SET/icon_16x16.png" 2>/dev/null
  sips -z 32 32 "$ICON_SRC" --out "$ICON_SET/icon_16x16@2x.png" 2>/dev/null
  sips -z 32 32 "$ICON_SRC" --out "$ICON_SET/icon_32x32.png" 2>/dev/null
  sips -z 64 64 "$ICON_SRC" --out "$ICON_SET/icon_32x32@2x.png" 2>/dev/null
  sips -z 128 128 "$ICON_SRC" --out "$ICON_SET/icon_128x128.png" 2>/dev/null
  sips -z 256 256 "$ICON_SRC" --out "$ICON_SET/icon_128x128@2x.png" 2>/dev/null
  sips -z 256 256 "$ICON_SRC" --out "$ICON_SET/icon_256x256.png" 2>/dev/null
  sips -z 512 512 "$ICON_SRC" --out "$ICON_SET/icon_256x256@2x.png" 2>/dev/null
  sips -z 512 512 "$ICON_SRC" --out "$ICON_SET/icon_512x512.png" 2>/dev/null
  sips -z 1024 1024 "$ICON_SRC" --out "$ICON_SET/icon_512x512@2x.png" 2>/dev/null

  # Convert to icns
  if command -v iconutil &> /dev/null; then
    iconutil -c icns "$ICON_SET" -o "${RESOURCES_DIR}/AppIcon.icns" 2>/dev/null
  fi
  rm -rf "$ICON_SET"
fi

# Create Info.plist
cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>RealSound</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIconName</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>com.realsound.app</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>RealSound</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSHumanReadableCopyright</key>
	<string>Copyright © 2024. All rights reserved.</string>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>NSUIElement</key>
	<true/>
</dict>
</plist>
EOF

# Create PkgInfo
echo -n "APPL????" > "${CONTENTS_DIR}/PkgInfo"

echo -e "${GREEN}✅ RealSound.app created successfully!${NC}"
echo -e "${BLUE}Location: $(pwd)/${APP_BUNDLE}${NC}"
echo ""
echo "To run the app:"
echo "  open ${APP_BUNDLE}"
echo ""
echo "To install to Applications folder:"
echo "  cp -r ${APP_BUNDLE} /Applications/"
