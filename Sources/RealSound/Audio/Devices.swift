import CoreAudio
import Foundation

struct AudioFailure: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

struct Output: Identifiable, Equatable {
  let id: String   // Core Audio UID. The numeric object ID is only valid in this snapshot.
  let object: AudioObjectID
  let name: String
  var transport: UInt32 = 0
  var channels = 2
  var sampleRate: Double = 0
  var alive = true
  var aggregate = false
  var level: Double?
  var muted = false

  var virtual: Bool { transport == kAudioDeviceTransportTypeVirtual }
  var available: Bool { alive && channels > 0 }
  var percent: Int? { level.map { muted ? 0 : Int(($0 * 100).rounded()) } }
}

struct Member: Identifiable, Equatable {
  let id: String
  let name: String
  var drift: Bool
}

struct MultiOutput: Identifiable, Equatable {
  var device: Output
  var members: [Member]
  var primary: String?
  var active: Set<String>
  var id: String { device.id }

  func sameConfiguration(as other: MultiOutput) -> Bool {
    id == other.id && device.name == other.device.name && primary == other.primary
      && members == other.members
  }
}

struct AudioState: Equatable {
  var outputs: [Output] = []
  var groups: [MultiOutput] = []
  var defaultUID: String?
  var effectsUID: String?
  var inputUID: String?

  func output(_ uid: String?) -> Output? { outputs.first { $0.id == uid } }
  func group(_ uid: String?) -> MultiOutput? { groups.first { $0.id == uid } }
  var current: Output? { output(defaultUID) }
  var currentGroup: MultiOutput? { group(defaultUID) }
  var speakers: [Output] { outputs.filter { !$0.aggregate && $0.available } }

  func connected(_ group: MultiOutput) -> [Output] {
    // A malformed external group must never supply duplicate keys to the volume mixer.
    var seen = Set<String>()
    return group.members.compactMap {
      guard seen.insert($0.id).inserted, group.active.contains($0.id), let item = output($0.id),
            item.available, !item.aggregate else { return nil }
      return item
    }
  }

  func ready(_ group: MultiOutput) -> Bool {
    let online = connected(group)
    return group.device.available && online.count >= 2 && online.count == group.members.count
      && online.contains { $0.id == group.primary }
  }

  var volumeTargets: [Output] {
    if let group = currentGroup {
      return connected(group).filter { !$0.virtual && $0.level != nil }
    }
    guard let current, !current.aggregate, current.available, current.level != nil else { return [] }
    return [current]
  }

  var volume: Int? { volumeTargets.compactMap(\.percent).max() }
  var supportsVolumeKeys: Bool { currentGroup != nil && volume != nil }

  func canRemove(_ group: MultiOutput) -> Bool {
    group.id.hasPrefix(GroupDraft.prefix) && group.id != defaultUID && group.id != effectsUID
      && group.id != inputUID
  }
}

struct GroupDraft {
  static let prefix = "com.realsound.multi."
  let original: MultiOutput?
  let uid: String
  var name: String
  var members: [String]
  var primary: String

  init(group: MultiOutput? = nil) {
    original = group
    uid = group?.id ?? Self.prefix + UUID().uuidString
    name = group?.device.name ?? ""
    members = group?.members.map(\.id) ?? []
    primary = group?.primary ?? members.first ?? ""
  }

  var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  var ordered: [String] { [primary] + members.filter { $0 != primary } }

  mutating func toggle(_ uid: String) {
    if members.contains(uid) {
      members.removeAll { $0 == uid }
      if primary == uid { primary = members.first ?? "" }
    } else {
      members.append(uid)
      if primary.isEmpty { primary = uid }
    }
  }

  func problem(in state: AudioState) -> String? {
    if let original {
      guard let live = state.group(uid), original.sameConfiguration(as: live) else {
        return "This output changed in Audio MIDI Setup. Reopen the editor."
      }
    } else if state.output(uid) != nil {
      return "This output already exists. Reopen the editor."
    }
    if title.isEmpty { return "Enter a name." }
    if state.outputs.contains(where: {
      $0.id != uid && $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame
    }) { return "That name is already in use." }
    guard members.count >= 2, Set(members).count == members.count else {
      return "Choose at least two outputs."
    }
    guard members.contains(primary) else { return "Choose a primary device." }
    guard Set(members).isSubset(of: state.speakers.map(\.id)) else {
      return "Reconnect or uncheck unavailable devices."
    }
    return nil
  }

  func matches(_ group: MultiOutput) -> Bool {
    group.id == uid && group.device.name == title && group.primary == primary
      && Set(group.members.map(\.id)) == Set(members) && group.members.count == members.count
  }
}
