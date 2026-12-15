<img src="Resources/AppIcon.png" width="96" height="96" align="right" alt="">

# RealSound

A macOS 14+ menu bar mixer for [multi-output devices in Audio MIDI Setup](https://support.apple.com/guide/audio-midi-setup/ams7c093f372/mac). It mirrors system playback to several connected outputs. Core Audio stores the devices, so they remain available when RealSound quits.

## Install

Download [RealSound for Apple silicon and Intel Macs](https://github.com/sofish/realsound/releases/latest/download/RealSound-macOS.zip). Unzip it, drag **RealSound** into **Applications**, then open it. Click the twin speakers in the menu bar.

The [latest release](https://github.com/sofish/realsound/releases/latest) includes a SHA-256 checksum. To verify your download, save both files to the same folder and run `shasum -a 256 -c RealSound-macOS.zip.sha256` there.

## Use

1. Connect your speakers to the Mac. Pair wireless devices in Bluetooth Settings first.
2. Open **New output** or **Create multi-output device**, enter a name, select at least two outputs and choose a primary clock. A wired device is a good starting point.
3. Choose **Create & Use**. Check the online count, then use **Test all** or a device's play button for a short, quiet chime. A test targets that device without changing the default route. Start with a comfortable hardware volume.
4. Click the current output name to switch to another group or a single output. **Edit** updates a multi-output device in place. To remove a RealSound-created output, switch away from it first, then choose **Edit → Remove**. Manage deletion of externally created devices in Audio MIDI Setup.

**Volume** uses the loudest adjustable physical member as the reference and preserves the relative levels of quieter speakers. Virtual outputs such as BlackHole have independent sliders. Hardware-only outputs require their own controls and may still be audible when adjustable speakers are muted. The menu bar omits the percentage when there is no adjustable output.

**Volume keys** are opt-in. With an adjustable multi-output device selected, click **Enable volume keys…** or choose **… → Volume keys for multi-output**. Allow RealSound in **System Settings → Privacy & Security → Input Monitoring**, then reopen the panel. If macOS asks you to quit and reopen RealSound, do so. RealSound remembers your choice while access is pending. A single output still uses normal macOS behavior.

If Input Monitoring already shows RealSound enabled after an upgrade but the panel still asks for permission, remove the old RealSound entry with **−** and use **+** to add the copy in **Applications**. Other functions work without Input Monitoring. Open at Login is optional.

RealSound changes the default media output only. Alert sounds, input devices and apps with explicit audio routes have independent settings. Online status means Core Audio reports an active member. It cannot verify an amplifier, speaker mute switch or acoustic alignment. [Clock synchronization and drift correction](https://support.apple.com/guide/audio-midi-setup/ams094c7edb4/mac) cannot eliminate every device's playback latency.

## Privacy

RealSound runs locally. It reads audio device settings through Core Audio and generates the test chime on your Mac. It has no analytics or network client and does not record microphone or system audio. If you enable volume keys, a listen-only event tap filters macOS system events for volume up, volume down and mute. It does not subscribe to ordinary keystrokes or block key presses. You can turn it off in the menu.

## Architecture

- `Audio/HAL.swift` reads Core Audio properties into immutable snapshots for the UI. Device UIDs identify routes and members. The full member list retains offline entries. Active member IDs are resolved back to UIDs for volume and readiness checks.
- `Audio/Routing.swift` validates drafts, creates public stacked outputs with a unique UID, and updates the existing composition in place. It keeps existing latency and synchronization settings where possible, assigns a primary clock, and enables drift correction for new secondary outputs. Ordinary aggregates and private or tapped devices stay outside the editor.
- The routing layer reads back membership, primary, active outputs and default output before reporting success. It detects stale edits, attempts rollback on incomplete changes and keeps a verified device when only activation fails.
- `Audio/AudioEngine.swift` serializes hardware operations off the main thread. `AudioObserver` tracks device changes, composition, defaults, rates and levels. The visible panel also reconciles with Core Audio every three seconds. Startup follows the system route without changing it.
- `Mixer.swift` publishes state on the main actor. The SwiftUI panel, editor, volume keys and test playback all use the same engine. Drafts never appear as real devices before Core Audio publishes them.

## Build and verification

With Xcode installed, run `./build-app.sh` to create and verify `RealSound.app` locally. The default build uses the host architecture and an ad hoc signature. Set `UNIVERSAL=1` for a universal binary. Set `CODESIGN_IDENTITY` to a Developer ID Application identity to sign with the hardened runtime and a secure timestamp. The script does not notarize, install or launch the app.

`swift test` runs the hardware-independent tests. Optional checks on a Mac with an idle, active multi-output device are available below.

```sh
# Create, edit, verify and remove temporary outputs. Send silent PCM to the temporary route.
REALSOUND_LIVE=1 swift test --filter LiveAudioTests

# Also briefly switch the media output to the matching temporary route and restore it.
REALSOUND_LIVE=1 REALSOUND_SWITCH=1 swift test --filter LiveAudioTests

# Render the menu and editor in an offscreen AppKit window using current device names.
REALSOUND_PREVIEWS="$PWD/.build/previews" swift test --filter PanelTests
```

The live tests use the current device membership, verify cleanup, and skip the route-switching test if the route is busy. Do not run switching tests while recording or sharing audio. For the independent command-line utility, run `swiftc vol.swift -o devvol` and then `./devvol list`.

## License

[MIT](LICENSE)
