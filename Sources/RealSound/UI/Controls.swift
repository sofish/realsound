import CoreAudio
import SwiftUI

extension Output {
  var symbol: String {
    if aggregate { return "hifispeaker.2.fill" }
    if virtual { return "waveform" }
    if name.localizedCaseInsensitiveContains("AirPods") { return "airpods" }
    if name.localizedCaseInsensitiveContains("headphone") { return "headphones" }
    switch transport {
    case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
    case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
    case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
    default: return "hifispeaker.fill"
    }
  }

  var kind: String {
    switch transport {
    case kAudioDeviceTransportTypeVirtual: return "Virtual"
    case kAudioDeviceTransportTypeBuiltIn: return "Built-in"
    case kAudioDeviceTransportTypeHDMI: return "HDMI"
    case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
    case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
    case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
    case kAudioDeviceTransportTypeUSB: return "USB"
    default: return "\(channels) ch"
    }
  }

  var rateText: String {
    "\(String(format: "%g", sampleRate / 1000)) kHz"
  }
}

struct LevelSlider: View {
  let label: String
  let value: Int
  let change: (Int) -> Void
  @State private var tracking: Double?
  @State private var dragging = false

  var body: some View {
    HStack(spacing: 6) {
      Slider(value: Binding(
        get: { tracking ?? Double(value) },
        set: { newValue in
          if dragging { tracking = newValue }
          change(Int(newValue.rounded()))
        }
      ), in: 0...100, onEditingChanged: { editing in
        dragging = editing
        if !editing { tracking = nil }
      })
      .accessibilityLabel(label)
      .accessibilityValue("\(Int(tracking ?? Double(value))) percent")
      Text("\(Int((tracking ?? Double(value)).rounded()))%").monospacedDigit()
        .frame(width: 39, alignment: .trailing)
    }
  }
}

struct MemberRow: View {
  @ObservedObject var mixer: Mixer
  let member: Member
  let item: Output?
  let primary: Bool
  let active: Bool

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: item?.symbol ?? "speaker.slash")
        .font(.system(size: 16)).frame(width: 23)
        .foregroundStyle(active ? Color.primary : .secondary)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(item?.name ?? member.name).fontWeight(.medium)
            .truncationMode(.middle).help(item?.name ?? member.name)
          if primary { Text("Primary").foregroundStyle(.tint).font(.caption).layoutPriority(1) }
          if item?.virtual == true { Text("Virtual").font(.caption).foregroundStyle(.secondary).layoutPriority(1) }
        }
        .lineLimit(1)
        if !active {
          Text(item?.available == true ? "Inactive" : "Offline").foregroundStyle(.orange).font(.callout)
        } else if let item, let value = item.percent {
          LevelSlider(label: item.name, value: value) { mixer.level(.set($0), member: member.id) }
            .controlSize(.small).font(.callout).foregroundStyle(.secondary)
        } else {
          Text("Fixed volume").font(.callout).foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        mixer.run(.audition(member.id))
      } label: {
        Image(systemName: "play.circle").font(.system(size: 17)).frame(width: 23, height: 28)
      }
      .buttonStyle(.plain).foregroundStyle(.secondary).disabled(!active)
      .accessibilityLabel("Test \(member.name)").help("Play a soft chime on \(member.name)")
    }
  }
}
