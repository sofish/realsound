# RealSound

A macOS 14+ menu bar mixer for [multi-output devices in Audio MIDI Setup](https://support.apple.com/guide/audio-midi-setup/ams7c093f372/mac). It mirrors system playback to several connected outputs. Core Audio stores the devices, so they remain available when RealSound quits.

## Use

1. Connect your speakers to the Mac. Pair wireless devices in Bluetooth Settings first.
2. Open **New output** or **Create multi-output device**, enter a name, select at least two outputs and choose a primary clock. A wired device is a good starting point.
3. Choose **Create & Use**. Check the online count, then use **Test all** or a device's play button for a short, quiet chime. A test targets that device without changing the default route. Start with a comfortable hardware volume.
4. Click the current output name to switch to another group or a single output. **Edit** updates a multi-output device in place. To remove a RealSound-created output, switch away from it first, then choose **Edit → Remove**. Manage deletion of externally created devices in Audio MIDI Setup.

**Volume** uses the loudest adjustable physical member as the reference and preserves the relative levels of quieter speakers. Virtual outputs such as BlackHole have independent sliders. Hardware-only outputs require their own controls and may still be audible when adjustable speakers are muted. The menu bar omits the percentage when there is no adjustable output.

**Volume keys** are opt-in under the ellipsis menu and require Input Monitoring. Only the current multi-output device receives key adjustments. A single output uses normal macOS behavior. Other functions work without Input Monitoring. Open at Login is optional.

RealSound changes the default media output only. Alert sounds, input devices and apps with explicit audio routes have independent settings. Online status means Core Audio reports an active member. It cannot verify an amplifier, speaker mute switch or acoustic alignment. [Clock synchronization and drift correction](https://support.apple.com/guide/audio-midi-setup/ams094c7edb4/mac) cannot eliminate every device's playback latency.

## Architecture

- `Audio/HAL.swift` reads Core Audio properties into immutable snapshots for the UI. Device UIDs identify routes and members. The full member list retains offline entries. Active member IDs are resolved back to UIDs for volume and readiness checks.
- `Audio/Routing.swift` validates drafts, creates public stacked outputs with a unique UID, and updates the existing composition in place. It keeps existing latency and synchronization settings where possible, assigns a primary clock, and enables drift correction for new secondary outputs. Ordinary aggregates and private or tapped devices stay outside the editor.
- The routing layer reads back membership, primary, active outputs and default output before reporting success. It detects stale edits, attempts rollback on incomplete changes and keeps a verified device when only activation fails.
- `Audio/AudioEngine.swift` serializes hardware operations off the main thread. `AudioObserver` tracks device changes, composition, defaults, rates and levels. The visible panel also reconciles with Core Audio every three seconds. Startup follows the system route without changing it.
- `Mixer.swift` publishes state on the main actor. The SwiftUI panel, editor, volume keys and test playback all use the same engine. Drafts never appear as real devices before Core Audio publishes them.

## Build and verification

Run `./build-app.sh` to create and verify `RealSound.app` locally. The default signature is ad hoc. Set `CODESIGN_IDENTITY` to use a local signing identity. The script does not install or launch the app.

`swift test` runs the hardware-independent tests. Optional checks on a Mac with an idle, active multi-output device are available below.

```sh
# Create, edit, verify and remove temporary outputs. Send silent PCM to the temporary route.
REALSOUND_LIVE=1 swift test --filter LiveAudioTests

# Also briefly switch the media output to the matching temporary route and restore it.
REALSOUND_LIVE=1 REALSOUND_SWITCH=1 swift test --filter LiveAudioTests

# Render the menu and editor in an offscreen AppKit window using current device names.
REALSOUND_PREVIEWS="$PWD/.build/previews" swift test --filter PanelTests
```

The live tests use the current device membership, verify cleanup, and skip the route-switching test if the route is busy. Do not run switching tests while recording or sharing audio. The standalone `vol.swift` and `devvol` utilities are independent of this app.
