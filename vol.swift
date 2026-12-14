// vol.swift
// macOS CLI: list output devices, get/set volume per device (works even if default output is a Multi-Output device)
// Build: swiftc vol.swift -o devvol -framework CoreAudio -framework AudioToolbox
// Usage:
//   ./devvol list
//   ./devvol get <device-id>
//   ./devvol get "<device name contains>"
//   ./devvol set <device-id> <0-100>
//   ./devvol set "<device name contains>" <0-100>

import Foundation
import CoreAudio
import AudioToolbox

// MARK: - Helpers

func die(_ msg: String, code: Int32 = 1) -> Never {
  fputs(msg + "\n", stderr)
  exit(code)
}

let groupConfigPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".devvol_groups.json")

struct DeviceGroup: Codable {
  let name: String
  let deviceIds: [UInt32]
}

func clamp<T: Comparable>(_ x: T, _ lo: T, _ hi: T) -> T { min(max(x, lo), hi) }

func formatOSStatus(_ s: OSStatus) -> String {
  // OSStatus is FourCC sometimes; provide both numeric and readable if possible
  let n = Int32(s)
  var fourCC = ""
  let v = UInt32(bitPattern: n)
  let bytes: [UInt8] = [
    UInt8((v >> 24) & 0xFF),
    UInt8((v >> 16) & 0xFF),
    UInt8((v >> 8) & 0xFF),
    UInt8(v & 0xFF),
  ]
  if bytes.allSatisfy({ $0 >= 32 && $0 <= 126 }) {
    fourCC = " ('" + String(bytes: bytes, encoding: .ascii)! + "')"
  }
  return "\(n)\(fourCC)"
}

struct AudioDeviceInfo {
  let id: AudioDeviceID
  let name: String
  let uid: String
  let outputChannels: Int
  let canSetVolume: Bool
  let currentVolumePct: Int? // best-effort
}

// MARK: - CoreAudio Property Utilities

func hasProperty(_ objectID: AudioObjectID, _ addr: inout AudioObjectPropertyAddress) -> Bool {
  AudioObjectHasProperty(objectID, &addr)
}

func isPropertySettable(_ objectID: AudioObjectID, _ addr: inout AudioObjectPropertyAddress) -> Bool {
  var settable: DarwinBoolean = false
  let s = AudioObjectIsPropertySettable(objectID, &addr, &settable)
  if s != noErr { return false }
  return settable.boolValue
}

func getStringProperty(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String {
  var addr = AudioObjectPropertyAddress(mSelector: selector,
                                        mScope: kAudioObjectPropertyScopeGlobal,
                                        mElement: kAudioObjectPropertyElementMain)
  var value: Unmanaged<CFString>?
  var size = UInt32(MemoryLayout.size(ofValue: value))
  let s = withUnsafeMutableBytes(of: &value) {
    AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, $0.baseAddress!)
  }
  guard s == noErr, let value else { return "" }
  return value.takeRetainedValue() as String
}

func getDeviceName(_ dev: AudioDeviceID) -> String {
  getStringProperty(AudioObjectID(dev), selector: kAudioObjectPropertyName)
}

func getDeviceUID(_ dev: AudioDeviceID) -> String {
  getStringProperty(AudioObjectID(dev), selector: kAudioDevicePropertyDeviceUID)
}

func getOutputChannelCount(_ dev: AudioDeviceID) -> Int {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                        mScope: kAudioDevicePropertyScopeOutput,
                                        mElement: kAudioObjectPropertyElementMain)

  guard hasProperty(AudioObjectID(dev), &addr) else { return 0 }

  var size: UInt32 = 0
  var s = AudioObjectGetPropertyDataSize(AudioObjectID(dev), &addr, 0, nil, &size)
  guard s == noErr, size >= MemoryLayout<AudioBufferList>.size else { return 0 }
  let capacity = size
  let ptr = UnsafeMutableRawPointer.allocate(byteCount: Int(capacity), alignment: MemoryLayout<AudioBufferList>.alignment)
  defer { ptr.deallocate() }

  s = AudioObjectGetPropertyData(AudioObjectID(dev), &addr, 0, nil, &size, ptr)
  guard s == noErr, size >= MemoryLayout<AudioBufferList>.size, size <= capacity else { return 0 }
  let buffers = UnsafeMutableAudioBufferListPointer(ptr.assumingMemoryBound(to: AudioBufferList.self))
  guard buffers.count > 0, AudioBufferList.sizeInBytes(maximumBuffers: buffers.count) <= size else { return 0 }
  return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func getAllDevices() -> [AudioDeviceID] {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                        mScope: kAudioObjectPropertyScopeGlobal,
                                        mElement: kAudioObjectPropertyElementMain)
  var size: UInt32 = 0
  var s = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
  if s != noErr { die("Failed to get device list size: \(formatOSStatus(s))") }

  let stride = MemoryLayout<AudioDeviceID>.stride
  guard size > 0, Int(size) % stride == 0 else { return [] }
  let count = Int(size) / stride
  var devices = Array(repeating: AudioDeviceID(0), count: count)
  s = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devices)
  if s != noErr { die("Failed to get device list: \(formatOSStatus(s))") }
  return Array(devices.prefix(Int(size) / stride))
}

// MARK: - Volume (best effort)

func canSetVolumeMaster(_ dev: AudioDeviceID) -> Bool {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                        mScope: kAudioDevicePropertyScopeOutput,
                                        mElement: kAudioObjectPropertyElementMain)
  return hasProperty(AudioObjectID(dev), &addr) && isPropertySettable(AudioObjectID(dev), &addr)
}

func canSetVolumePerChannel(_ dev: AudioDeviceID, channel: UInt32) -> Bool {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                        mScope: kAudioDevicePropertyScopeOutput,
                                        mElement: channel)
  return hasProperty(AudioObjectID(dev), &addr) && isPropertySettable(AudioObjectID(dev), &addr)
}

func getVolumeMaster(_ dev: AudioDeviceID) -> Float32? {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                        mScope: kAudioDevicePropertyScopeOutput,
                                        mElement: kAudioObjectPropertyElementMain)
  guard hasProperty(AudioObjectID(dev), &addr) else { return nil }
  var vol: Float32 = 0
  var size = UInt32(MemoryLayout<Float32>.size)
  let s = AudioObjectGetPropertyData(AudioObjectID(dev), &addr, 0, nil, &size, &vol)
  if s != noErr { return nil }
  return vol
}

func getVolumeChannel(_ dev: AudioDeviceID, channel: UInt32) -> Float32? {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                        mScope: kAudioDevicePropertyScopeOutput,
                                        mElement: channel)
  guard hasProperty(AudioObjectID(dev), &addr) else { return nil }
  var vol: Float32 = 0
  var size = UInt32(MemoryLayout<Float32>.size)
  let s = AudioObjectGetPropertyData(AudioObjectID(dev), &addr, 0, nil, &size, &vol)
  if s != noErr { return nil }
  return vol
}

func setVolumeMaster(_ dev: AudioDeviceID, scalar: Float32) throws {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                        mScope: kAudioDevicePropertyScopeOutput,
                                        mElement: kAudioObjectPropertyElementMain)
  guard hasProperty(AudioObjectID(dev), &addr) else { throw NSError(domain: "devvol", code: 1, userInfo: [NSLocalizedDescriptionKey: "Master volume not supported"]) }
  guard isPropertySettable(AudioObjectID(dev), &addr) else { throw NSError(domain: "devvol", code: 2, userInfo: [NSLocalizedDescriptionKey: "Master volume not settable"]) }

  var v = scalar
  let size = UInt32(MemoryLayout<Float32>.size)
  let s = AudioObjectSetPropertyData(AudioObjectID(dev), &addr, 0, nil, size, &v)
  if s != noErr { throw NSError(domain: "devvol", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to set master volume: \(formatOSStatus(s))"]) }
}

func setVolumeChannel(_ dev: AudioDeviceID, channel: UInt32, scalar: Float32) throws {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                        mScope: kAudioDevicePropertyScopeOutput,
                                        mElement: channel)
  guard hasProperty(AudioObjectID(dev), &addr) else { throw NSError(domain: "devvol", code: 10, userInfo: [NSLocalizedDescriptionKey: "Channel \(channel) volume not supported"]) }
  guard isPropertySettable(AudioObjectID(dev), &addr) else { throw NSError(domain: "devvol", code: 11, userInfo: [NSLocalizedDescriptionKey: "Channel \(channel) volume not settable"]) }

  var v = scalar
  let size = UInt32(MemoryLayout<Float32>.size)
  let s = AudioObjectSetPropertyData(AudioObjectID(dev), &addr, 0, nil, size, &v)
  if s != noErr { throw NSError(domain: "devvol", code: 12, userInfo: [NSLocalizedDescriptionKey: "Failed to set channel \(channel) volume: \(formatOSStatus(s))"]) }
}

func bestEffortCurrentVolumePct(_ dev: AudioDeviceID, channels: Int) -> Int? {
  if let m = getVolumeMaster(dev) { return Int(round(Double(clamp(m, 0, 1) * 100))) }
  // try channel 1 (Left) or average of 1..channels if available
  if channels <= 0 { return nil }
  var vals: [Float32] = []
  for ch in 1...channels {
    if let v = getVolumeChannel(dev, channel: UInt32(ch)) {
      vals.append(v)
    }
  }
  guard !vals.isEmpty else { return nil }
  let avg = vals.reduce(0, +) / Float32(vals.count)
  return Int(round(Double(clamp(avg, 0, 1) * 100)))
}

func deviceSupportsSetVolume(_ dev: AudioDeviceID, channels: Int) -> Bool {
  if canSetVolumeMaster(dev) { return true }
  if channels <= 0 { return false }
  // if any output channel is settable, we consider it settable
  for ch in 1...channels {
    if canSetVolumePerChannel(dev, channel: UInt32(ch)) { return true }
  }
  return false
}

// MARK: - Device Selection

func collectOutputDevices() -> [AudioDeviceInfo] {
  let devs = getAllDevices()
  var out: [AudioDeviceInfo] = []
  for d in devs {
    let channels = getOutputChannelCount(d)
    if channels <= 0 { continue } // only keep devices with output channels
    let name = getDeviceName(d)
    let uid = getDeviceUID(d)
    let canSet = deviceSupportsSetVolume(d, channels: channels)
    let cur = bestEffortCurrentVolumePct(d, channels: channels)
    out.append(AudioDeviceInfo(id: d, name: name, uid: uid, outputChannels: channels, canSetVolume: canSet, currentVolumePct: cur))
  }
  // stable-ish ordering
  out.sort { a, b in
    if a.name == b.name { return a.id < b.id }
    return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
  }
  return out
}

func findDevice(_ devices: [AudioDeviceInfo], token: String) -> AudioDeviceInfo? {
  // device-id numeric exact
  if let id = UInt32(token) {
    return devices.first(where: { $0.id == id })
  }
  let t = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  if t.isEmpty { return nil }

  // exact UID match
  if let m = devices.first(where: { $0.uid.lowercased() == t }) { return m }

  // name contains (case-insensitive); if multiple, pick shortest name match then lowest id
  let matches = devices.filter { $0.name.lowercased().contains(t) }
  if matches.isEmpty { return nil }
  return matches.sorted {
    if $0.name.count == $1.name.count { return $0.id < $1.id }
    return $0.name.count < $1.name.count
  }.first
}

// MARK: - Group Management

func loadGroups() -> [String: DeviceGroup] {
  guard FileManager.default.fileExists(atPath: groupConfigPath.path) else { return [:] }
  do {
    let data = try Data(contentsOf: groupConfigPath)
    let groups = try JSONDecoder().decode([String: DeviceGroup].self, from: data)
    return groups
  } catch {
    fputs("Warning: Failed to load groups: \(error)\n", stderr)
    return [:]
  }
}

func saveGroups(_ groups: [String: DeviceGroup]) {
  do {
    let data = try JSONEncoder().encode(groups)
    try data.write(to: groupConfigPath)
  } catch {
    die("Failed to save groups: \(error)")
  }
}

func createGroup(_ groupName: String, deviceIds: [UInt32], allDevices: [AudioDeviceInfo]) {
  var groups = loadGroups()

  // Validate all device IDs exist
  for devId in deviceIds {
    if !allDevices.contains(where: { $0.id == devId }) {
      die("Device not found: \(devId)")
    }
  }

  groups[groupName] = DeviceGroup(name: groupName, deviceIds: deviceIds)
  saveGroups(groups)
  print("Group '\(groupName)' created with devices: \(deviceIds)")
}

func deleteGroup(_ groupName: String) {
  var groups = loadGroups()
  if groups.removeValue(forKey: groupName) != nil {
    saveGroups(groups)
    print("Group '\(groupName)' deleted")
  } else {
    die("Group not found: \(groupName)")
  }
}

func listGroups() {
  let groups = loadGroups()
  if groups.isEmpty {
    print("No groups defined")
    return
  }

  for (name, group) in groups.sorted(by: { $0.key < $1.key }) {
    print("[\(name)] devices: \(group.deviceIds.map { String($0) }.joined(separator: ", "))")
  }
}

func setGroupVolume(_ groupName: String, targetPct: Int, allDevices: [AudioDeviceInfo]) {
  let groups = loadGroups()
  guard let group = groups[groupName] else {
    die("Group not found: \(groupName)")
  }

  // Get current volumes for all devices in group
  var deviceVolumes: [(id: UInt32, name: String, currentPct: Int)] = []
  var maxPct = 0

  for devId in group.deviceIds {
    guard let dev = allDevices.first(where: { $0.id == devId }) else {
      die("Device not found in group: \(devId)")
    }
    guard let currentPct = dev.currentVolumePct else {
      die("Cannot read volume for device: [\\(dev.id)] \(dev.name)")
    }
    deviceVolumes.append((id: devId, name: dev.name, currentPct: currentPct))
    maxPct = max(maxPct, currentPct)
  }

  // Calculate scaling factor based on max volume
  let clampedTarget = clamp(targetPct, 0, 100)
  let scaleFactor = maxPct > 0 ? Double(clampedTarget) / Double(maxPct) : 1.0

  // Set volumes for all devices
  for (devId, _, currentPct) in deviceVolumes {
    let newPct = Int(round(Double(currentPct) * scaleFactor))
    let finalPct = clamp(newPct, 0, 100)

    guard let dev = allDevices.first(where: { $0.id == devId }) else { continue }
    guard dev.canSetVolume else {
      fputs("Warning: Cannot set volume for [\(dev.id)] \(dev.name)\n", stderr)
      continue
    }

    let scalar = Float32(finalPct) / 100.0
    do {
      if canSetVolumeMaster(dev.id) {
        try setVolumeMaster(dev.id, scalar: scalar)
      } else {
        var setCount = 0
        for ch in 1...dev.outputChannels {
          if canSetVolumePerChannel(dev.id, channel: UInt32(ch)) {
            try setVolumeChannel(dev.id, channel: UInt32(ch), scalar: scalar)
            setCount += 1
          }
        }
        if setCount == 0 {
          fputs("Warning: No settable channels for [\(dev.id)] \(dev.name)\n", stderr)
        }
      }
      print("[\(dev.id)] \(dev.name) \(currentPct)% -> \(finalPct)%")
    } catch {
      fputs("Warning: Failed to set volume for [\(dev.id)] \(dev.name): \(error.localizedDescription)\n", stderr)
    }
  }
}

// MARK: - Commands

func usage() -> Never {
  die("""
  Usage:
    devvol list
    devvol get <device-id|name-substring|uid>
    devvol set <device-id|name-substring|uid> <0-100>
    devvol group <group-name> <device-id> [device-id ...]
    devvol group_delete <group-name>
    devvol group_list
    devvol <group-name> <0-100>

  Examples:
    ./devvol list
    ./devvol get "USB"
    ./devvol set 73 35
    ./devvol set "MacBook" 15
    ./devvol group speakers 79 85 92
    ./devvol group_list
    ./devvol speakers 50
    ./devvol group_delete speakers
  """, code: 2)
}

let args = CommandLine.arguments
guard args.count >= 2 else { usage() }

let cmd = args[1]
let devices = collectOutputDevices()

switch cmd {
case "list":
  if devices.isEmpty {
    print("No output devices found.")
    exit(0)
  }
  for d in devices {
    let volStr = d.currentVolumePct.map { "\($0)%" } ?? "n/a"
    let setStr = d.canSetVolume ? "settable" : "not-settable"
    print("[\(d.id)] \(d.name) | ch=\(d.outputChannels) | vol=\(volStr) | \(setStr) | uid=\(d.uid)")
  }

case "get":
  guard args.count >= 3 else { usage() }
  let token = args[2]
  guard let dev = findDevice(devices, token: token) else {
    die("Device not found for: \(token)")
  }
  let volStr = dev.currentVolumePct.map { "\($0)%" } ?? "n/a"
  print("[\(dev.id)] \(dev.name) | vol=\(volStr) | canSet=\(dev.canSetVolume) | uid=\(dev.uid)")

case "set":
  guard args.count >= 4 else { usage() }
  let token = args[2]
  guard let dev = findDevice(devices, token: token) else {
    die("Device not found for: \(token)")
  }
  guard let pct = Int(args[3]) else { die("Invalid volume percent: \(args[3])") }
  let clampedPct = clamp(pct, 0, 100)
  let scalar = Float32(clampedPct) / 100.0

  if !dev.canSetVolume {
    die("Device does not support software volume control: [\(dev.id)] \(dev.name)")
  }

  do {
    if canSetVolumeMaster(dev.id) {
      try setVolumeMaster(dev.id, scalar: scalar)
    } else {
      // best-effort: set all channels that are settable
      var setCount = 0
      for ch in 1...dev.outputChannels {
        if canSetVolumePerChannel(dev.id, channel: UInt32(ch)) {
          try setVolumeChannel(dev.id, channel: UInt32(ch), scalar: scalar)
          setCount += 1
        }
      }
      if setCount == 0 {
        die("No settable output channels found for device: [\(dev.id)] \(dev.name)")
      }
    }
    // Print updated value
    let newPct = bestEffortCurrentVolumePct(dev.id, channels: dev.outputChannels).map { "\($0)%" } ?? "\(clampedPct)%"
    print("[\(dev.id)] \(dev.name) volume -> \(newPct)")
  } catch {
    die("Failed to set volume: \(error.localizedDescription)")
  }

case "group":
  guard args.count >= 4 else { usage() }
  let groupName = args[2]
  var deviceIds: [UInt32] = []
  for i in 3..<args.count {
    guard let devId = UInt32(args[i]) else {
      die("Invalid device ID: \(args[i])")
    }
    deviceIds.append(devId)
  }
  createGroup(groupName, deviceIds: deviceIds, allDevices: devices)

case "group_list":
  listGroups()

case "group_delete":
  guard args.count >= 3 else { usage() }
  deleteGroup(args[2])

default:
  // Try to interpret as group volume setting: devvol <group-name> <0-100>
  if args.count == 3 {
    guard let pct = Int(args[2]) else { usage() }
    setGroupVolume(args[1], targetPct: pct, allDevices: devices)
  } else {
    usage()
  }
}

