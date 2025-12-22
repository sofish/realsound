import SwiftUI
import CoreAudio
import AudioToolbox
import AppKit

@main
struct VolumeControlApp: App {
  @StateObject private var audioManager = AudioDeviceManager()
  @State private var defaultVolume: Int = 50
  @State private var volumeUpdateTimer: Timer?

  var body: some Scene {
    MenuBarExtra(
      content: {
        MenuBarView(audioManager: audioManager)
          .padding(0)
          .onAppear {
            startVolumeTimer()
          }
          .onDisappear {
            stopVolumeTimer()
          }
      },
      label: {
        if let selected = audioManager.selectedGroup,
           let maxVol = audioManager.getGroupMaxVolume(selected) {
          HStack(spacing: 2) {
            Image(systemName: "waveform.circle")
              .font(.system(size: 11))
            Text("\(maxVol)%")
              .font(.caption)
              .fontWeight(.semibold)
          }
        } else {
          HStack(spacing: 2) {
            Image(systemName: "waveform.circle")
              .font(.system(size: 11))
            Text("\(defaultVolume)%")
              .font(.caption)
              .fontWeight(.semibold)
          }
        }
      }
    )
    .menuBarExtraStyle(.window)
  }

  private func startVolumeTimer() {
    volumeUpdateTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
      updateDefaultVolume()
    }
    updateDefaultVolume()
  }

  private func stopVolumeTimer() {
    volumeUpdateTimer?.invalidate()
    volumeUpdateTimer = nil
  }

  private func updateDefaultVolume() {
    // 获取系统默认输出设备
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    var deviceID: AudioDeviceID = 0
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)

    let status = AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      0,
      nil,
      &size,
      &deviceID
    )

    guard status == noErr else { return }

    // 获取设备音量
    var volume: Float32 = 0
    size = UInt32(MemoryLayout<Float32>.size)

    address.mSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    address.mScope = kAudioDevicePropertyScopeOutput

    let volumeStatus = AudioObjectGetPropertyData(
      deviceID,
      &address,
      0,
      nil,
      &size,
      &volume
    )

    if volumeStatus == noErr {
      defaultVolume = Int(round(Double(volume) * 100))
    }
  }
}


