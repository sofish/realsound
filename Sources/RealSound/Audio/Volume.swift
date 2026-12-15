import AudioToolbox
import Foundation

struct VolumeControls {
  let gain: [Property]
  let mute: Property

  init(_ item: Output) {
    let object = item.object
    mute = Property(object, kAudioDevicePropertyMute, output: true)
    let main = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar]
      .map { Property(object, $0, output: true) }
    if let control = main.first(where: { $0.writable && $0.scalar != nil }) {
      gain = [control]
    } else {
      gain = (0..<item.channels).map {
        Property(object, kAudioDevicePropertyVolumeScalar, output: true, element: UInt32($0 + 1))
      }.filter(\.writable)
    }
  }

  var watched: [Property] { gain + (mute.exists ? [mute] : []) }
  var muted: Bool { mute.exists && mute.number == 1 }
  var level: Double? {
    guard let value = gain.compactMap(\.scalar).filter(\.isFinite).max() else { return nil }
    return Double(min(1, max(0, value)))
  }

  func set(_ target: Double, on item: Output) throws {
    try HAL.require(item)
    guard !gain.isEmpty else { throw AudioFailure("Fixed volume on \(item.name).") }
    let peak = level ?? 0
    for control in gain {
      let ratio = peak > 0 ? Double(control.scalar ?? Float(peak)) / peak : 1
      try control.write(Float(min(1, max(0, target * ratio))), "Adjust \(item.name)")
    }
    if target > 0 && muted {
      try mute.write(UInt32(0), "Unmute \(item.name)")
    }
  }
}

enum LevelAction: Equatable {
  case set(Int)
  case step(Int)
  case toggleMute
}

/// Retain each device's relative level through zero. A route never inherits another route's mix.
struct Mix {
  private var saved: [String: [String: Double]] = [:]

  mutating func levels(_ action: LevelAction, route: String, targets: [Output]) -> [String: Double] {
    let current = Dictionary(uniqueKeysWithValues: targets.compactMap { item in
      item.level.map { (item.id, item.muted ? 0.0 : $0) }
    })
    let peak = current.values.max() ?? 0
    if peak > 0 { saved[route] = current }
    let prior = saved[route] ?? Dictionary(uniqueKeysWithValues: targets.map {
      ($0.id, $0.level ?? 0)
    })
    let reference = peak > 0 ? current : prior.filter { current[$0.key] != nil }
    let loudest = reference.values.max() ?? 0
    let newLevel: Double
    switch action {
    case .toggleMute:
      newLevel = peak > 0 ? 0 : (loudest > 0 ? loudest : 0.2)
    case .set(let percent):
      newLevel = Double(percent) / 100
    case .step(let delta):
      newLevel = peak + Double(delta) / 100
    }
    return Dictionary(uniqueKeysWithValues: current.keys.map { uid in
      let ratio = loudest > 0 ? (reference[uid] ?? 0) / loudest : 1
      return (uid, min(1, max(0, newLevel)) * ratio)
    })
  }
}
