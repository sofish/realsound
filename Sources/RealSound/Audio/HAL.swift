import AudioToolbox
import Foundation

typealias SelectorID = AudioObjectPropertySelector

struct Property: Hashable {
  let object: AudioObjectID
  let selector: SelectorID
  var scope = kAudioObjectPropertyScopeGlobal
  var element: UInt32 = 0

  init(_ object: AudioObjectID, _ selector: SelectorID, output: Bool = false, element: UInt32 = 0) {
    self.object = object
    self.selector = selector
    if output { scope = kAudioDevicePropertyScopeOutput }
    self.element = element
  }

  var address: AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
  }

  var exists: Bool {
    var key = address
    return AudioObjectHasProperty(object, &key)
  }

  var writable: Bool {
    var key = address
    var flag: DarwinBoolean = false
    return exists && AudioObjectIsPropertySettable(object, &key, &flag) == noErr && flag.boolValue
  }

  private func read<T>(_ initial: T) -> T? {
    var key = address
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutableBytes(of: &value) {
      AudioObjectGetPropertyData(object, &key, 0, nil, &size, $0.baseAddress!)
    }
    return status == noErr && size == MemoryLayout<T>.size ? value : nil
  }

  var number: UInt32? { read(UInt32.zero) }
  var rate: Double? { read(Double.zero) }
  var scalar: Float? { read(Float.zero) }
  var value: AnyObject? {
    let result = read(nil as Unmanaged<CFTypeRef>?) ?? nil
    return result?.takeRetainedValue()
  }
  var string: String? { value as? String }

  func objects() throws -> [AudioObjectID] {
    var key = address
    var bytes: UInt32 = 0
    try check(AudioObjectGetPropertyDataSize(object, &key, 0, nil, &bytes), "Read device list size")
    let stride = UInt32(MemoryLayout<AudioObjectID>.stride)
    guard bytes > 0 else { return [] }
    guard bytes % stride == 0 else { throw AudioFailure("Invalid device list size.") }
    var ids = [AudioObjectID](repeating: 0, count: Int(bytes / stride))
    let status = ids.withUnsafeMutableBytes {
      AudioObjectGetPropertyData(object, &key, 0, nil, &bytes, $0.baseAddress!)
    }
    try check(status, "Read device list")
    return Array(ids.prefix(Int(bytes / stride)))
  }

  var outputChannels: Int {
    var key = address
    var bytes: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &key, 0, nil, &bytes) == noErr,
          bytes >= MemoryLayout<AudioBufferList>.size else { return 0 }
    let capacity = bytes
    let storage = UnsafeMutableRawPointer.allocate(
      byteCount: Int(capacity), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { storage.deallocate() }
    guard AudioObjectGetPropertyData(object, &key, 0, nil, &bytes, storage) == noErr,
          bytes >= MemoryLayout<AudioBufferList>.size, bytes <= capacity else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to: AudioBufferList.self))
    guard list.count > 0, AudioBufferList.sizeInBytes(maximumBuffers: list.count) <= bytes else { return 0 }
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
  }

  func write<T: Numeric>(_ value: T, _ operation: String) throws {
    try writeBytes(value, operation)
  }

  func writeObject(_ value: CFTypeRef, _ operation: String) throws {
    try withExtendedLifetime(value) {
      try writeBytes(Unmanaged.passUnretained(value), operation)
    }
  }

  private func writeBytes<T>(_ value: T, _ operation: String) throws {
    var key = address
    let status = withUnsafeBytes(of: value) {
      AudioObjectSetPropertyData(object, &key, 0, nil, UInt32($0.count), $0.baseAddress!)
    }
    try check(status, operation)
  }
}

func check(_ status: OSStatus, _ operation: String) throws {
  guard status == noErr else { throw AudioFailure("\(operation) failed (OSStatus \(status)).") }
}

enum HAL {
  static let system = AudioObjectID(kAudioObjectSystemObject)
  static let defaultOutput = Property(system, kAudioHardwarePropertyDefaultOutputDevice)
  static let defaultEffects = Property(system, kAudioHardwarePropertyDefaultSystemOutputDevice)
  static let defaultInput = Property(system, kAudioHardwarePropertyDefaultInputDevice)
  static let devices = Property(system, kAudioHardwarePropertyDevices)

  static func uid(_ object: AudioObjectID) -> String? {
    guard object != kAudioObjectUnknown else { return nil }
    return Property(object, kAudioDevicePropertyDeviceUID).string
  }

  static func require(_ output: Output) throws {
    guard uid(output.object) == output.id else {
      throw AudioFailure("\(output.name) changed or disconnected. Try again.")
    }
  }

  static func snapshot() throws -> AudioState {
    var state = AudioState()
    state.defaultUID = defaultOutput.number.flatMap(uid)
    state.effectsUID = defaultEffects.number.flatMap(uid)
    state.inputUID = defaultInput.number.flatMap(uid)
    for object in try devices.objects() {
      guard let id = uid(object), !id.isEmpty,
            let deviceClass = Property(object, kAudioObjectPropertyClass).number else { continue }
      let aggregate = deviceClass == kAudioAggregateDeviceClassID
      let channels = Property(object, kAudioDevicePropertyStreamConfiguration, output: true).outputChannels
      guard channels > 0 || aggregate else { continue }
      var item = Output(id: id, object: object,
                        name: Property(object, kAudioObjectPropertyName).string ?? id,
                        transport: Property(object, kAudioDevicePropertyTransportType).number ?? 0,
                        channels: channels,
                        sampleRate: Property(object, kAudioDevicePropertyNominalSampleRate).rate ?? 0,
                        alive: Property(object, kAudioDevicePropertyDeviceIsAlive).number == 1,
                        aggregate: aggregate)
      if aggregate {
        if let group = try multiOutput(item) { state.groups.append(group) }
      } else {
        let controls = VolumeControls(item)
        item.level = controls.level
        item.muted = controls.muted
      }
      state.outputs.append(item)
    }
    state.outputs.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    state.groups.sort { $0.device.name.localizedStandardCompare($1.device.name) == .orderedAscending }
    return state
  }

  static func composition(_ device: Output) throws -> [String: Any] {
    try require(device)
    guard let data = Property(device.object, kAudioAggregateDevicePropertyComposition).value as? [String: Any],
          data[kAudioAggregateDeviceUIDKey] as? String == device.id else {
      throw AudioFailure("Couldn’t read the configuration of \(device.name).")
    }
    return data
  }

  static func isMultiOutput(_ data: [String: Any]) -> Bool {
    // Match Audio MIDI Setup's stacked output. Ordinary aggregates expose consecutive channels.
    (data[kAudioAggregateDeviceIsStackedKey] as? NSNumber)?.boolValue == true
      && (data[kAudioAggregateDeviceIsPrivateKey] as? NSNumber)?.boolValue != true
      && (data[kAudioAggregateDeviceTapListKey] as? [Any] ?? []).isEmpty
  }

  private static func multiOutput(_ device: Output) throws -> MultiOutput? {
    let object = device.object
    guard let data = try? composition(device), isMultiOutput(data) else { return nil }
    let parts = data[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]] ?? []
    let full = Property(object, kAudioAggregateDevicePropertyFullSubDeviceList).value as? [String]
      ?? parts.compactMap { $0[kAudioSubDeviceUIDKey] as? String }
    let members = full.map { id in
      let part = parts.first { $0[kAudioSubDeviceUIDKey] as? String == id }
      return Member(id: id, name: part?[kAudioSubDeviceNameKey] as? String ?? id,
                    drift: (part?[kAudioSubDeviceDriftCompensationKey] as? NSNumber)?.boolValue == true)
    }
    let active = try Property(object, kAudioAggregateDevicePropertyActiveSubDeviceList).objects()
    let primary = Property(object, kAudioAggregateDevicePropertyMainSubDevice).string
      ?? data[kAudioAggregateDeviceMainSubDeviceKey] as? String
    return MultiOutput(device: device, members: members, primary: primary,
                       active: Set(active.compactMap(uid)))
  }
}
