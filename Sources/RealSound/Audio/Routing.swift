import CoreAudio
import Foundation

protocol AudioBackend {
  func snapshot() throws -> AudioState
  func configuration(_ item: Output) throws -> [String: Any]
  func create(_ configuration: [String: Any]) throws -> AudioObjectID
  func update(_ item: Output, _ configuration: [String: Any]) throws
  func remove(_ item: Output) throws
  func select(_ item: Output) throws
}

struct CoreAudioBackend: AudioBackend {
  func snapshot() throws -> AudioState { try HAL.snapshot() }

  func configuration(_ item: Output) throws -> [String: Any] {
    let data = try HAL.composition(item)
    guard HAL.isMultiOutput(data) else { throw AudioFailure("This is not a multi-output device.") }
    return data
  }

  func create(_ configuration: [String: Any]) throws -> AudioObjectID {
    var object = AudioObjectID(kAudioObjectUnknown)
    try check(AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &object),
              "Create multi-output device")
    return object
  }

  func update(_ item: Output, _ configuration: [String: Any]) throws {
    try HAL.require(item)
    try Property(item.object, kAudioAggregateDevicePropertyComposition)
      .writeObject(configuration as CFDictionary, "Edit \(item.name)")
  }

  func remove(_ item: Output) throws {
    try HAL.require(item)
    try check(AudioHardwareDestroyAggregateDevice(item.object), "Remove \(item.name)")
  }

  func select(_ item: Output) throws {
    try HAL.require(item)
    try HAL.defaultOutput.write(item.object, "Use \(item.name)")
  }
}

extension GroupDraft {
  func configuration(keeping previous: [String: Any] = [:]) -> [String: Any] {
    var data = previous
    let old = data[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]] ?? []
    let parts: [[String: Any]] = ordered.map { id in
      var part = old.first { $0[kAudioSubDeviceUIDKey] as? String == id } ?? [:]
      part[kAudioSubDeviceUIDKey] = id
      // Preserve existing latency and sync choices unless a device changes clock role.
      if id == primary {
        part[kAudioSubDeviceDriftCompensationKey] = 0
      } else if id == original?.primary || part[kAudioSubDeviceDriftCompensationKey] == nil {
        part[kAudioSubDeviceDriftCompensationKey] = 1
      }
      return part
    }
    if original?.primary != primary { data.removeValue(forKey: kAudioAggregateDeviceClockDeviceKey) }
    data[kAudioAggregateDeviceNameKey] = title
    data[kAudioAggregateDeviceUIDKey] = uid
    data[kAudioAggregateDeviceIsPrivateKey] = 0
    data[kAudioAggregateDeviceIsStackedKey] = 1
    data[kAudioAggregateDeviceMainSubDeviceKey] = primary
    data[kAudioAggregateDeviceSubDeviceListKey] = parts
    return data
  }
}

/// Runs only on the audio worker. A successful OSStatus acknowledges a request, not its result.
struct Routing {
  var backend: AudioBackend = CoreAudioBackend()
  var timeout: TimeInterval = 3

  @discardableResult
  func wait(for reason: String, until matches: (AudioState) -> Bool) throws -> AudioState {
    let end = ProcessInfo.processInfo.systemUptime + timeout
    repeat {
      if let state = try? backend.snapshot(), matches(state) { return state }
      if ProcessInfo.processInfo.systemUptime >= end { break }
      Thread.sleep(forTimeInterval: 0.06)
    } while true
    throw AudioFailure("macOS didn’t confirm \(reason). Check Audio MIDI Setup.")
  }

  func select(_ uid: String) throws {
    let before = try backend.snapshot()
    guard let item = before.output(uid), item.available else {
      throw AudioFailure("This output is unavailable.")
    }
    if item.aggregate {
      guard let group = before.group(uid), before.ready(group) else {
        throw AudioFailure("Reconnect missing devices or edit the multi-output first.")
      }
    }
    guard before.defaultUID != uid else { return }
    try backend.select(item)
    do {
      try wait(for: "the switch to \(item.name)") { state in
        guard state.defaultUID == uid, state.current?.available == true else { return false }
        if let group = before.group(uid) {
          guard let live = state.currentGroup, live.sameConfiguration(as: group) else { return false }
          return state.ready(live)
        }
        return true
      }
    } catch {
      // Only undo our own switch. A different current UID belongs to the user or macOS.
      let live = try backend.snapshot()
      if live.defaultUID == uid, let group = live.currentGroup, !live.ready(group),
         let previous = live.output(before.defaultUID), previous.available {
        try backend.select(previous)
        try wait(for: "restoring \(previous.name)") { $0.defaultUID == previous.id }
      }
      throw error
    }
  }

  func save(_ draft: GroupDraft, activate: Bool) throws {
    let state = try backend.snapshot()
    if let error = draft.problem(in: state) { throw AudioFailure(error) }
    func applied(_ state: AudioState) -> Bool {
      guard let group = state.group(draft.uid) else { return false }
      return draft.matches(group) && state.ready(group)
    }

    if let original = state.group(draft.uid) {
      let previous = try backend.configuration(original.device)
      try backend.update(original.device, draft.configuration(keeping: previous))
      do {
        try wait(for: "the updated devices", until: applied)
      } catch {
        let latest = try backend.snapshot()
        guard let current = latest.group(draft.uid) else { throw error }
        if original.sameConfiguration(as: current) { throw error }
        guard draft.matches(current) else {
          throw AudioFailure("Configuration changed during the edit. Review it in Audio MIDI Setup.")
        }
        try backend.update(current.device, previous)
        try wait(for: "restoring the previous setup") {
          $0.group(draft.uid).map { original.sameConfiguration(as: $0) } == true
        }
        throw AudioFailure("Some devices didn’t connect. Restored the previous setup.")
      }
    } else {
      let object = try backend.create(draft.configuration())
      do {
        try wait(for: "all members of \(draft.title)", until: applied)
      } catch {
        let latest = try backend.snapshot()
        if let new = latest.group(draft.uid), new.device.object == object,
           new.device.name == draft.title, latest.canRemove(new) {
          try backend.remove(new.device)
          try wait(for: "cleanup") { $0.output(draft.uid) == nil }
        }
        throw error
      }
    }

    if activate {
      do { try select(draft.uid) }
      catch { throw SavedButInactive(name: draft.title, cause: error) }
    }
  }

  func remove(_ group: MultiOutput) throws {
    let state = try backend.snapshot()
    guard let live = state.group(group.id), live.sameConfiguration(as: group),
          state.canRemove(live) else {
      throw AudioFailure("Output changed or is in use. Choose a different output first.")
    }
    try backend.remove(live.device)
    try wait(for: "removal") { $0.output(group.id) == nil }
  }
}

struct SavedButInactive: LocalizedError {
  let name: String
  let cause: Error
  var errorDescription: String? { "\(name) was saved. \(cause.localizedDescription)" }
}
