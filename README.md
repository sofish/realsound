# Mixer

A macOS menu bar app for controlling multiple audio devices as a group via a single volume control.

## Requirements

- macOS 12+
- [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole) installed

## Setup

1. Install BlackHole 2ch
2. Set BlackHole 2ch as your system output device
3. Build and run the app: `swift build && open .build/debug/VolumeControl.app`

## Usage

1. **Create a Group**: Click the menu bar icon → "Add Group" → select devices to control together
2. **Select a Group**: Choose which group to control from the dropdown
3. **Control Volume**: Adjust system volume via keyboard or menu → all devices in the group will sync

## How It Works

The app monitors BlackHole 2ch's volume changes and applies them to all devices in your selected group.
