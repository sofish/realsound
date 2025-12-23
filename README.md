# RealSound

A macOS menu bar app for controlling multiple audio devices as a group via a single volume control.

## Requirements

- macOS 14+

## Setup

Build and run: `./build-app.sh` or `swift build && .build/debug/RealSound`

### Input Monitoring Permission

To use volume keys (Volume Up/Down/Mute) for controlling volume, you need to grant Input Monitoring permission:

1. Open **System Settings** → **Privacy & Security**
2. Select **Input Monitoring** from the left sidebar
3. Click the **+** button and add RealSound.app
4. Restart the app (or system) for changes to take effect

## Usage

1. **Create Group**: Click menu bar → "Add" → select devices
2. **Select Group**: Choose group from dropdown
3. **Control Volume**: Use volume keys or slider → all devices in group sync
4. **Mute**: Press mute key to mute; volume keys restore previous volume

