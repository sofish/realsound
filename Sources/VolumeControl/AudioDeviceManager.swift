import Foundation
import CoreAudio
import AudioToolbox
import Combine

struct AudioDeviceInfo: Codable {
  let id: AudioDeviceID
  let name: String
  let uid: String
  let outputChannels: Int
  let canSetVolume: Bool
  let currentVolumePct: Int?
}

struct DeviceGroup {
  let name: String
  var aggregateDeviceId: AudioDeviceID
  var deviceIds: [UInt32]

  // Channel configuration based on device count
  var configuration: String {
    switch deviceIds.count {
    case 0:
      return "Mono"
    case 1:
      return "Stereo"
    case 2:
      return "Quadraphonic"
    default:
      return "Hexagonal"
    }
  }
}

enum AudioError: Error, LocalizedError {
  case deviceNotFound(String)
  case operationFailed(String)
  case invalidInput(String)

  var errorDescription: String? {
    switch self {
    case .deviceNotFound(let msg):
      return "Device not found: \(msg)"
    case .operationFailed(let msg):
      return "Operation failed: \(msg)"
    case .invalidInput(let msg):
      return "Invalid input: \(msg)"
    }
  }
}

// MARK: - CoreAudio Channel Layout Tags
private let kAudioChannelLayoutTag_Mono: UInt32 = (100 << 16) | 1
private let kAudioChannelLayoutTag_Stereo: UInt32 = (101 << 16) | 2
private let kAudioChannelLayoutTag_Quadraphonic: UInt32 = (108 << 16) | 4
private let kAudioChannelLayoutTag_Hexagonal: UInt32 = (110 << 16) | 6

class AudioDeviceManager: ObservableObject {
  @Published var devices: [AudioDeviceInfo] = []
  @Published var groups: [String: DeviceGroup] = [:]
  @Published var selectedGroup: String?

  private var deviceChangeCallback: AudioObjectPropertyListenerProc?
  private var defaultOutputCallback: AudioObjectPropertyListenerProc?
  private var blackholeVolumeCallback: AudioObjectPropertyListenerProc?
  private var refreshTimer: Timer?

  // For tracking BlackHole volume changes
  private var blackholeDeviceId: AudioDeviceID = 0
  private var lastBlackholeVolume: Float32 = 0
  private var volumeChangeHandler: ((VolumeChangeDirection) -> Void)?
  private var isUpdatingFromSlider = false  // ← 新增：防止 slider 调整触发监听

  enum VolumeChangeDirection {
    case up
    case down
  }

  // Expose handler setter for VolumeControlApp
  func onVolumeChange(_ handler: @escaping (VolumeChangeDirection) -> Void) {
    volumeChangeHandler = handler
  }


  init() {
    refreshDevices()
    scanSystemAggregateDevices()
    // Load last selected group from UserDefaults
    self.selectedGroup = UserDefaults.standard.string(forKey: "selectedGroup")

    // If no group is selected, auto-select the first one
    if selectedGroup == nil, let firstGroup = groups.keys.sorted().first {
      self.selectedGroup = firstGroup
    }

    // Restore the selected group as default output if it exists
    if let groupName = selectedGroup, let group = groups[groupName] {
      let result = setDefaultOutputDevice(group.aggregateDeviceId)
      switch result {
      case .success():
        break
      case .failure(_):
        break
      }
    }

    // Start monitoring device changes
    startMonitoringDeviceChanges()
    startMonitoringDefaultOutputDevice()
    startMonitoringBlackholeVolume()
  }

  deinit {
    stopMonitoringDeviceChanges()
    stopMonitoringDefaultOutputDevice()
    stopMonitoringBlackholeVolume()
    refreshTimer?.invalidate()
  }

  func refreshDevices() {
    devices = collectOutputDevices()
  }

  // MARK: - Scanning System Aggregate Devices

  func scanSystemAggregateDevices() {
    var newGroups: [String: DeviceGroup] = [:]

    let allDevices = getAllDevices()
    for deviceId in allDevices {
      if isAggregateDevice(deviceId) {
        let name = getDeviceName(deviceId)
        let subDeviceIds = getSubDeviceIds(deviceId)
        let group = DeviceGroup(
          name: name,
          aggregateDeviceId: deviceId,
          deviceIds: subDeviceIds
        )
        newGroups[name] = group
      }
    }

    groups = newGroups
  }

  // MARK: - Monitoring Device Changes

  func startMonitoringDeviceChanges() {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    let callback: AudioObjectPropertyListenerProc = {
      (objectID, numAddresses, addresses, clientData) in
      guard let clientData = clientData else { return noErr }

      let manager = Unmanaged<AudioDeviceManager>
                      .fromOpaque(clientData)
                      .takeUnretainedValue()

      DispatchQueue.main.async {
        manager.scheduleRefresh()
      }

      return noErr
    }

    deviceChangeCallback = callback
    let selfPtr = Unmanaged.passUnretained(self).toOpaque()

    let status = AudioObjectAddPropertyListener(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      callback,
      selfPtr
    )

    if status == noErr {
      // Successfully started monitoring
    } else {
      // Failed to start monitoring
    }
  }

  func stopMonitoringDeviceChanges() {
    guard let callback = deviceChangeCallback else { return }

    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    let selfPtr = Unmanaged.passUnretained(self).toOpaque()
    let status = AudioObjectRemovePropertyListener(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      callback,
      selfPtr
    )

    if status == noErr {
      // Successfully stopped monitoring
    } else {
      // Warning stopping device monitoring
    }
  }

  func startMonitoringDefaultOutputDevice() {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    let callback: AudioObjectPropertyListenerProc = {
      (objectID, numAddresses, addresses, clientData) in
      guard let clientData = clientData else { return noErr }

      let manager = Unmanaged<AudioDeviceManager>
                      .fromOpaque(clientData)
                      .takeUnretainedValue()

      DispatchQueue.main.async {
        manager.updateSelectedGroupFromSystemDefault()
      }

      return noErr
    }

    defaultOutputCallback = callback
    let selfPtr = Unmanaged.passUnretained(self).toOpaque()

    let status = AudioObjectAddPropertyListener(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      callback,
      selfPtr
    )

    if status == noErr {
      // Successfully started monitoring
    } else {
      // Failed to start monitoring
    }
  }

  func stopMonitoringDefaultOutputDevice() {
    guard let callback = defaultOutputCallback else { return }

    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    let selfPtr = Unmanaged.passUnretained(self).toOpaque()
    let status = AudioObjectRemovePropertyListener(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      callback,
      selfPtr
    )

    if status == noErr {
      // Successfully stopped monitoring
    } else {
      // Warning stopping default output monitoring
    }
  }

  // MARK: - BlackHole Volume Monitoring

  func startMonitoringBlackholeVolume() {
    // Find BlackHole 2ch device
    let allDevices = getAllDevices()

    for deviceId in allDevices {
      let deviceName = getDeviceName(deviceId)
      if deviceName.contains("BlackHole") {
        blackholeDeviceId = deviceId
        print("✅ Found BlackHole device: \(deviceName) (ID: \(deviceId))")

        // Set BlackHole as default output device so volume keys control it
        let result = setDefaultOutputDevice(deviceId)
        switch result {
        case .success():
          print("✅ BlackHole set as default output device")
        case .failure(let error):
          print("❌ Failed to set BlackHole as default: \(error)")
        }

        // Set initial volume
        updateLastBlackholeVolume()

        // Monitor volume changes
        var volumeAddress = AudioObjectPropertyAddress(
          mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
          mScope: kAudioDevicePropertyScopeOutput,
          mElement: kAudioObjectPropertyElementMain
        )

        let callback: AudioObjectPropertyListenerProc = {
          (objectID, numAddresses, addresses, clientData) in
          guard let clientData = clientData else { return noErr }

          let manager = Unmanaged<AudioDeviceManager>
                          .fromOpaque(clientData)
                          .takeUnretainedValue()

          DispatchQueue.main.async {
            manager.handleBlackholeVolumeChange()
          }

          return noErr
        }

        blackholeVolumeCallback = callback
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let status = AudioObjectAddPropertyListener(
          AudioObjectID(blackholeDeviceId),
          &volumeAddress,
          callback,
          selfPtr
        )

        if status == noErr {
          print("✅ BlackHole volume monitoring started")
        } else {
          print("❌ Failed to add BlackHole volume listener")
        }

        break
      }
    }

    if blackholeDeviceId == 0 {
      print("❌ BlackHole device not found!")
    }
  }

  func stopMonitoringBlackholeVolume() {
    guard let callback = blackholeVolumeCallback else { return }
    guard blackholeDeviceId != 0 else { return }

    var volumeAddress = AudioObjectPropertyAddress(
      mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
      mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain
    )

    let selfPtr = Unmanaged.passUnretained(self).toOpaque()
    let status = AudioObjectRemovePropertyListener(
      AudioObjectID(blackholeDeviceId),
      &volumeAddress,
      callback,
      selfPtr
    )
  }

  private func updateLastBlackholeVolume() {
    guard blackholeDeviceId != 0 else { return }

    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
      mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain
    )

    var volume: Float32 = 0
    var size = UInt32(MemoryLayout<Float32>.size)

    let status = AudioObjectGetPropertyData(
      AudioObjectID(blackholeDeviceId),
      &address,
      0,
      nil,
      &size,
      &volume
    )

    if status == noErr {
      lastBlackholeVolume = volume
    }
  }

  private func handleBlackholeVolumeChange() {
    guard blackholeDeviceId != 0 else { return }

    // 如果是 slider 在更新，忽略这次变化
    if isUpdatingFromSlider {
      print("⏭️  BlackHole volume changed but isUpdatingFromSlider=true, ignoring")
      return
    }

    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
      mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain
    )

    var currentVolume: Float32 = 0
    var size = UInt32(MemoryLayout<Float32>.size)

    let status = AudioObjectGetPropertyData(
      AudioObjectID(blackholeDeviceId),
      &address,
      0,
      nil,
      &size,
      &currentVolume
    )

    guard status == noErr else { return }

    // Detect volume change direction
    let direction: VolumeChangeDirection = currentVolume > lastBlackholeVolume ? .up : .down

    // Update last volume
    lastBlackholeVolume = currentVolume

    print("🎚️  BlackHole volume changed: \(direction == .up ? "UP" : "DOWN")")

    // Call the handler
    volumeChangeHandler?(direction)
  }

  func scheduleRefresh() {
    refreshTimer?.invalidate()
    refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
      self?.refreshDevices()
      self?.scanSystemAggregateDevices()
    }
  }

  func updateSelectedGroupFromSystemDefault() {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    var defaultDeviceId: AudioDeviceID = 0
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)

    let status = AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      0,
      nil,
      &size,
      &defaultDeviceId
    )

    guard status == noErr else {
      return
    }

    // Find which group (aggregate device) is now the default
    for (groupName, group) in groups {
      if group.aggregateDeviceId == defaultDeviceId {
        if selectedGroup != groupName {
          selectedGroup = groupName
          UserDefaults.standard.set(groupName, forKey: "selectedGroup")
        }
        return
      }
    }

    // The system default is a physical device, not an aggregate device
    // We should clear selectedGroup if it was previously set
    if selectedGroup != nil {
      selectedGroup = nil
      UserDefaults.standard.removeObject(forKey: "selectedGroup")
    }
  }

  func createGroup(_ groupName: String, deviceIds: [UInt32]) -> Result<Void, AudioError> {
    // Validate all device IDs exist
    for devId in deviceIds {
      if !devices.contains(where: { $0.id == devId }) {
        return .failure(.deviceNotFound(String(devId)))
      }
    }

    // If deviceIds is empty, create group without aggregate device
    // The aggregate device will be created when the first device is added
    if deviceIds.isEmpty {
      let group = DeviceGroup(
        name: groupName,
        aggregateDeviceId: 0,  // No aggregate device yet
        deviceIds: []
      )
      groups[groupName] = group
      return .success(())
    }

    // Create aggregate device with provided devices
    let aggregateId = createAggregateDevice(groupName: groupName, deviceIds: deviceIds)
    if aggregateId == 0 {
      return .failure(.operationFailed("Failed to create aggregate device"))
    }

    // Add the group to our groups dictionary
    let group = DeviceGroup(
      name: groupName,
      aggregateDeviceId: aggregateId,
      deviceIds: deviceIds
    )
    groups[groupName] = group

    return .success(())
  }

  func deleteGroup(_ groupName: String) -> Result<Void, AudioError> {
    if let group = groups.removeValue(forKey: groupName) {
      // Destroy aggregate device
      destroyAggregateDevice(group.aggregateDeviceId)

      // Clear selection if this was the selected group
      if selectedGroup == groupName {
        selectedGroup = nil
        UserDefaults.standard.removeObject(forKey: "selectedGroup")
      }

      // Rescan to reflect the deletion
      scanSystemAggregateDevices()
      return .success(())
    } else {
      return .failure(.deviceNotFound(groupName))
    }
  }

  func setDeviceVolume(deviceId: UInt32, percent: Int) -> Result<Void, AudioError> {
    guard let dev = devices.first(where: { $0.id == deviceId }) else {
      return .failure(.deviceNotFound(String(deviceId)))
    }

    guard dev.canSetVolume else {
      return .failure(.operationFailed("Device does not support software volume control"))
    }

    let clampedPct = clamp(percent, 0, 100)
    let scalar = Float32(clampedPct) / 100.0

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
          return .failure(.operationFailed("No settable output channels found"))
        }
      }
      // Refresh to get updated volume
      refreshDevices()
      return .success(())
    } catch {
      return .failure(.operationFailed("Failed to set volume: \(error.localizedDescription)"))
    }
  }

  func setGroupVolume(groupName: String, targetPct: Int) -> Result<Void, AudioError> {
    guard let group = groups[groupName] else {
      print("❌ setGroupVolume: Group '\(groupName)' not found")
      return .failure(.deviceNotFound(groupName))
    }

    print("🔊 setGroupVolume: \(groupName) to \(targetPct)%, devices: \(group.deviceIds.count)")

    // 设置标记，告诉 BlackHole 监听器我们在更新，不要触发监听
    isUpdatingFromSlider = true

    let clampedTarget = clamp(targetPct, 0, 100)
    let scalar = Float32(clampedTarget) / 100.0

    var successCount = 0
    var failureCount = 0

    // Set the same volume for all devices in group
    for devId in group.deviceIds {
      guard let dev = devices.first(where: { $0.id == devId }) else {
        print("  ⚠️  Device \(devId) not found (might be disconnected)")
        failureCount += 1
        continue
      }

      print("  📱 Setting \(dev.name)... canSetVolume: \(dev.canSetVolume)")

      guard dev.canSetVolume else {
        print("    ⚠️  Cannot set volume")
        continue
      }

      do {
        if canSetVolumeMaster(dev.id) {
          try setVolumeMaster(dev.id, scalar: scalar)
          print("    ✓ Set master volume")
          successCount += 1
        } else {
          var channelCount = 0
          for ch in 1...dev.outputChannels {
            if canSetVolumePerChannel(dev.id, channel: UInt32(ch)) {
              try setVolumeChannel(dev.id, channel: UInt32(ch), scalar: scalar)
              print("    ✓ Set channel \(ch)")
              channelCount += 1
            }
          }
          if channelCount > 0 {
            successCount += 1
          }
        }
      } catch {
        print("    ❌ Error: \(error)")
        failureCount += 1
      }
    }

    refreshDevices()
    print("✓ setGroupVolume complete: \(successCount) success, \(failureCount) failed")

    // 清除标记，恢复正常的 BlackHole 监听
    isUpdatingFromSlider = false

    // 只要至少设置了一个设备就算成功
    return successCount > 0 ? .success(()) : .failure(.operationFailed("No devices could be set"))
  }

  func getGroupMaxVolume(_ groupName: String) -> Int? {
    guard let group = groups[groupName] else { return nil }
    let volumes = group.deviceIds.compactMap { id in
      devices.first(where: { $0.id == id })?.currentVolumePct
    }
    return volumes.isEmpty ? nil : volumes.max()
  }

  func selectGroup(_ groupName: String) {
    selectedGroup = groupName
    UserDefaults.standard.set(groupName, forKey: "selectedGroup")

    // Set as default output device if aggregate device exists
    if let group = groups[groupName], group.aggregateDeviceId > 0 {
      let result = setDefaultOutputDevice(group.aggregateDeviceId)
      switch result {
      case .success():
        break
      case .failure(_):
        break
      }
    }
  }

  func addDeviceToGroup(_ deviceId: UInt32, groupName: String) -> Result<Void, AudioError> {
    guard let device = devices.first(where: { $0.id == deviceId }) else {
      return .failure(.deviceNotFound(String(deviceId)))
    }

    // Prevent adding aggregate/multi-output devices to groups
    if device.name.lowercased().contains("mixer:") || device.uid.lowercased().contains("com.mixer.group") {
      return .failure(.operationFailed("Cannot add multi-output device to a group"))
    }

    guard let group = groups[groupName] else {
      return .failure(.deviceNotFound(groupName))
    }

    // Remove device from all other groups first
    for (otherGroupName, otherGroup) in groups {
      if otherGroupName != groupName {
        var updatedDevices = otherGroup.deviceIds
        updatedDevices.removeAll { $0 == deviceId }
        if updatedDevices.isEmpty {
          groups.removeValue(forKey: otherGroupName)
        } else {
          var updatedGroup = otherGroup
          updatedGroup.deviceIds = updatedDevices
          groups[otherGroupName] = updatedGroup
        }
      }
    }

    // Add to target group if not already there
    var updatedGroup = group
    if !updatedGroup.deviceIds.contains(deviceId) {
      updatedGroup.deviceIds.append(deviceId)

      // Recreate aggregate device with updated device list
      destroyAggregateDevice(updatedGroup.aggregateDeviceId)
      let newAggregateId = createAggregateDevice(groupName: groupName, deviceIds: updatedGroup.deviceIds)
      if newAggregateId == 0 {
        return .failure(.operationFailed("Failed to recreate aggregate device"))
      }

      updatedGroup.aggregateDeviceId = newAggregateId
      groups[groupName] = updatedGroup
    }

    // Only refresh device list, don't rescan all aggregate devices
    // (scanning would overwrite our newly created aggregate device)
    refreshDevices()
    return .success(())
  }

  func removeDeviceFromGroup(_ deviceId: UInt32) -> Result<Void, AudioError> {
    for (groupName, group) in groups {
      if group.deviceIds.contains(deviceId) {
        var updatedDevices = group.deviceIds
        updatedDevices.removeAll { $0 == deviceId }

        if updatedDevices.isEmpty {
          // Keep the group but mark it as empty (aggregateDeviceId = 0)
          destroyAggregateDevice(group.aggregateDeviceId)
          var updatedGroup = group
          updatedGroup.aggregateDeviceId = 0
          updatedGroup.deviceIds = []
          groups[groupName] = updatedGroup
        } else {
          // Update group with remaining devices and recreate aggregate device
          var updatedGroup = group
          updatedGroup.deviceIds = updatedDevices
          destroyAggregateDevice(updatedGroup.aggregateDeviceId)
          let newAggregateId = createAggregateDevice(groupName: groupName, deviceIds: updatedGroup.deviceIds)
          if newAggregateId == 0 {
            return .failure(.operationFailed("Failed to recreate aggregate device"))
          }

          updatedGroup.aggregateDeviceId = newAggregateId
          groups[groupName] = updatedGroup
        }
      }
    }

    // Only refresh device list, don't rescan all aggregate devices
    // (scanning would overwrite our changes)
    refreshDevices()
    return .success(())
  }

  // MARK: - Multi-Output Device Management

  func createAggregateDevice(groupName: String, deviceIds: [UInt32]) -> AudioDeviceID {
    // Build subdevice list - these are the devices that will be in the aggregate
    var subDevices: [[AnyHashable: Any]] = []

    for devId in deviceIds {
      guard let device = devices.first(where: { $0.id == devId }) else {
        continue
      }
      let subDevice: [AnyHashable: Any] = [
        kAudioSubDeviceUIDKey: device.uid,
        kAudioSubDeviceDriftCompensationKey: true
      ]
      subDevices.append(subDevice)
    }

    guard !subDevices.isEmpty else {
      return 0
    }

    // Create aggregate device dictionary
    // Strip "Mixer: " prefix if it already exists to avoid duplication
    let cleanGroupName = groupName.hasPrefix("Mixer: ") ? String(groupName.dropFirst(7)) : groupName
    let aggregateName = "Mixer: \(cleanGroupName)"
    let aggregateUID = "com.mixer.group.\(cleanGroupName)"

    let description: [AnyHashable: Any] = [
      kAudioAggregateDeviceNameKey: aggregateName,
      kAudioAggregateDeviceUIDKey: aggregateUID,
      kAudioAggregateDeviceIsPrivateKey: false,
      kAudioAggregateDeviceSubDeviceListKey: subDevices
    ]

    var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    let result = AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateDeviceID)

    if result == kAudioHardwareNoError {

      // Add a delay for device to be registered and enabled
      usleep(500000) // 500ms - give CoreAudio time to fully register and initialize

      // Refresh devices list to pick up the new aggregate device
      refreshDevices()

      // Configure the aggregate device with proper channel layout
      setChannelLayoutWithExplicitMapping(aggregateDeviceID, deviceCount: deviceIds.count)

      // Enable drift compensation on each subdevice
      for devId in deviceIds {
        enableDriftCompensationForSubDevice(devId)
      }

      return AudioDeviceID(aggregateDeviceID)
    } else {
      return 0
    }
  }

  private func printAggregateDeviceInfo(_ deviceId: AudioObjectID) {
    // Diagnostic function - intentionally left empty for production
  }

  private func enableSubDeviceInAggregate(_ aggregateDeviceId: AudioObjectID, subDeviceId: UInt32) {
    // This function is no longer needed - CoreAudio automatically enables subdevices
    // that are included in the kAudioAggregateDeviceSubDeviceListKey during creation
    // Keeping as placeholder for reference
  }

  private func enableDriftCompensationForSubDevice(_ subDeviceId: AudioDeviceID) {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioSubDevicePropertyDriftCompensation,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    // Check if the property exists and is settable
    guard hasProperty(subDeviceId, &address) else {
      return
    }

    guard isPropertySettable(subDeviceId, &address) else {
      return
    }

    // Set drift compensation value (1 = enabled, 0 = disabled)
    var driftCompensationValue: UInt32 = 1
    let dataSize = UInt32(MemoryLayout<UInt32>.size)

    let status = AudioObjectSetPropertyData(
      subDeviceId,
      &address,
      0,
      nil,
      dataSize,
      &driftCompensationValue
    )
  }

  private func getChannelLayoutTag(for deviceCount: Int) -> AudioChannelLayoutTag {
    switch deviceCount {
    case 0:
      return AudioChannelLayoutTag(kAudioChannelLayoutTag_Mono)
    case 1:
      return AudioChannelLayoutTag(kAudioChannelLayoutTag_Stereo)
    case 2:
      return AudioChannelLayoutTag(kAudioChannelLayoutTag_Quadraphonic)
    default: // 3+
      return AudioChannelLayoutTag(kAudioChannelLayoutTag_Hexagonal)
    }
  }

  private func setChannelLayoutForAggregateDevice(_ deviceId: AudioDeviceID, layoutTag: AudioChannelLayoutTag) -> Bool {
    // For aggregate devices with explicit channel mapping, we need to use custom channel layouts
    // This function tries both the tag-based approach and custom channel descriptions

    // Approach 1: Try simple tag-based layout first
    let layoutPtr = UnsafeMutablePointer<AudioChannelLayout>.allocate(capacity: 1)
    defer { layoutPtr.deallocate() }

    layoutPtr.pointee.mChannelLayoutTag = layoutTag
    layoutPtr.pointee.mChannelBitmap = AudioChannelBitmap(rawValue: 0)
    layoutPtr.pointee.mNumberChannelDescriptions = 0

    // Try to set the preferred channel layout
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyPreferredChannelLayout,
      mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain
    )

    // Check if property exists and is settable
    if hasProperty(deviceId, &address) && isPropertySettable(deviceId, &address) {
      let dataSize = UInt32(MemoryLayout<AudioChannelLayout>.size)
      let status = AudioObjectSetPropertyData(
        AudioObjectID(deviceId),
        &address,
        0,
        nil,
        dataSize,
        layoutPtr
      )

      if status == noErr {
        return true
      }
    }

    return false
  }

  private func setChannelLayoutWithExplicitMapping(_ deviceId: AudioDeviceID, deviceCount: Int) {
    // Set channel layout based on device count
    // The device order in the aggregate device determines the channel routing

    let layoutTag: AudioChannelLayoutTag

    switch deviceCount {
    case 1:
      layoutTag = AudioChannelLayoutTag(kAudioChannelLayoutTag_Stereo)
    case 2:
      layoutTag = AudioChannelLayoutTag(kAudioChannelLayoutTag_Quadraphonic)
    default:
      layoutTag = AudioChannelLayoutTag(kAudioChannelLayoutTag_Hexagonal)
    }

    // Create a simple channel layout with just the tag
    var layout = AudioChannelLayout()
    layout.mChannelLayoutTag = layoutTag
    layout.mChannelBitmap = AudioChannelBitmap(rawValue: 0)
    layout.mNumberChannelDescriptions = 0

    // Set the channel layout property
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyPreferredChannelLayout,
      mScope: kAudioDevicePropertyScopeOutput,
      mElement: kAudioObjectPropertyElementMain
    )

    // Try to set the property, but don't fail if it's not supported
    _ = AudioObjectSetPropertyData(
      AudioObjectID(deviceId),
      &address,
      0,
      nil,
      UInt32(MemoryLayout<AudioChannelLayout>.size),
      &layout
    )
  }

  private func configuration(for deviceCount: Int) -> String {
    switch deviceCount {
    case 0:
      return "Mono"
    case 1:
      return "Stereo"
    case 2:
      return "Quadraphonic"
    default:
      return "Hexagonal"
    }
  }

  func destroyAggregateDevice(_ deviceId: AudioDeviceID) {
    _ = AudioHardwareDestroyAggregateDevice(deviceId)
  }

  func setDefaultOutputDevice(_ deviceId: AudioDeviceID) -> Result<Void, AudioError> {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    var mutableDeviceId = deviceId
    let dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)

    let status = AudioObjectSetPropertyData(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      0,
      nil,
      dataSize,
      &mutableDeviceId
    )

    if status == noErr {
      return .success(())
    } else {
      return .failure(.operationFailed("Failed to set default output device: \(status)"))
    }
  }

  // MARK: - Aggregate Device Detection

  private func isAggregateDevice(_ deviceId: AudioDeviceID) -> Bool {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioObjectPropertyClass,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    var deviceClass: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    let status = AudioObjectGetPropertyData(
      AudioObjectID(deviceId),
      &address,
      0,
      nil,
      &size,
      &deviceClass
    )

    return status == noErr && deviceClass == kAudioAggregateDeviceClassID
  }

  private func getSubDeviceIds(_ aggregateDeviceId: AudioDeviceID) -> [AudioDeviceID] {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioAggregateDevicePropertyActiveSubDeviceList,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )

    var size: UInt32 = 0
    var status = AudioObjectGetPropertyDataSize(aggregateDeviceId, &address, 0, nil, &size)

    if status != noErr || size == 0 { return [] }

    var subDevices = Array(repeating: AudioDeviceID(0),
                          count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    status = AudioObjectGetPropertyData(aggregateDeviceId, &address, 0, nil, &size, &subDevices)

    return status == noErr ? subDevices : []
  }

  // MARK: - CoreAudio Helpers (extracted from vol.swift)

  private func clamp<T: Comparable>(_ x: T, _ lo: T, _ hi: T) -> T {
    min(max(x, lo), hi)
  }

  private func hasProperty(_ objectID: AudioObjectID, _ addr: inout AudioObjectPropertyAddress) -> Bool {
    AudioObjectHasProperty(objectID, &addr)
  }

  private func isPropertySettable(_ objectID: AudioObjectID, _ addr: inout AudioObjectPropertyAddress) -> Bool {
    var settable: DarwinBoolean = false
    let s = AudioObjectIsPropertySettable(objectID, &addr, &settable)
    if s != noErr { return false }
    return settable.boolValue
  }

  private func getStringProperty(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String {
    var addr = AudioObjectPropertyAddress(mSelector: selector,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    var cfStr: CFString = "" as CFString
    var size = UInt32(MemoryLayout<CFString>.size)
    let s = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &cfStr)
    if s != noErr { return "" }
    return cfStr as String
  }

  private func getDeviceName(_ dev: AudioDeviceID) -> String {
    getStringProperty(AudioObjectID(dev), selector: kAudioObjectPropertyName)
  }

  private func getDeviceUID(_ dev: AudioDeviceID) -> String {
    getStringProperty(AudioObjectID(dev), selector: kAudioDevicePropertyDeviceUID)
  }

  private func getOutputChannelCount(_ dev: AudioDeviceID) -> Int {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                          mScope: kAudioDevicePropertyScopeOutput,
                                          mElement: kAudioObjectPropertyElementMain)

    guard hasProperty(AudioObjectID(dev), &addr) else { return 0 }

    var size: UInt32 = 0
    var s = AudioObjectGetPropertyDataSize(AudioObjectID(dev), &addr, 0, nil, &size)
    if s != noErr { return 0 }

    let ptr = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { ptr.deallocate() }

    s = AudioObjectGetPropertyData(AudioObjectID(dev), &addr, 0, nil, &size, ptr)
    if s != noErr { return 0 }

    let abl = ptr.bindMemory(to: AudioBufferList.self, capacity: 1)
    let bufferCount = Int(abl.pointee.mNumberBuffers)

    var channels = 0
    withUnsafePointer(to: &abl.pointee.mBuffers) { buffersPtr in
      let audioBuffers = UnsafeBufferPointer(start: buffersPtr, count: bufferCount)
      for b in audioBuffers {
        channels += Int(b.mNumberChannels)
      }
    }
    return channels
  }

  private func getAllDevices() -> [AudioDeviceID] {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    var s = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
    if s != noErr { return [] }

    let count = Int(size) / MemoryLayout<AudioDeviceID>.size
    var devices = Array(repeating: AudioDeviceID(0), count: count)
    s = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devices)
    if s != noErr { return [] }
    return devices
  }

  private func canSetVolumeMaster(_ dev: AudioDeviceID) -> Bool {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                          mScope: kAudioDevicePropertyScopeOutput,
                                          mElement: kAudioObjectPropertyElementMain)
    return hasProperty(AudioObjectID(dev), &addr) && isPropertySettable(AudioObjectID(dev), &addr)
  }

  private func canSetVolumePerChannel(_ dev: AudioDeviceID, channel: UInt32) -> Bool {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                          mScope: kAudioDevicePropertyScopeOutput,
                                          mElement: channel)
    return hasProperty(AudioObjectID(dev), &addr) && isPropertySettable(AudioObjectID(dev), &addr)
  }

  private func getVolumeMaster(_ dev: AudioDeviceID) -> Float32? {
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

  private func getVolumeChannel(_ dev: AudioDeviceID, channel: UInt32) -> Float32? {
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

  private func bestEffortCurrentVolumePct(_ dev: AudioDeviceID, channels: Int) -> Int? {
    if let m = getVolumeMaster(dev) { return Int(round(Double(clamp(m, 0, 1) * 100))) }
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

  private func deviceSupportsSetVolume(_ dev: AudioDeviceID, channels: Int) -> Bool {
    if canSetVolumeMaster(dev) { return true }
    if channels <= 0 { return false }
    for ch in 1...channels {
      if canSetVolumePerChannel(dev, channel: UInt32(ch)) { return true }
    }
    return false
  }

  private func collectOutputDevices() -> [AudioDeviceInfo] {
    let devs = getAllDevices()
    var out: [AudioDeviceInfo] = []
    for d in devs {
      let channels = getOutputChannelCount(d)
      if channels <= 0 { continue }
      let name = getDeviceName(d)
      let uid = getDeviceUID(d)

      // Filter out aggregate/multi-output devices
      if name.lowercased().contains("mixer:") || uid.lowercased().contains("com.mixer.group") {
        continue
      }

      let canSet = deviceSupportsSetVolume(d, channels: channels)
      let cur = bestEffortCurrentVolumePct(d, channels: channels)
      out.append(AudioDeviceInfo(id: d, name: name, uid: uid, outputChannels: channels, canSetVolume: canSet, currentVolumePct: cur))
    }
    out.sort { a, b in
      if a.name == b.name { return a.id < b.id }
      return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
    return out
  }

  private func setVolumeMaster(_ dev: AudioDeviceID, scalar: Float32) throws {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                          mScope: kAudioDevicePropertyScopeOutput,
                                          mElement: kAudioObjectPropertyElementMain)
    guard hasProperty(AudioObjectID(dev), &addr) else { throw NSError(domain: "devvol", code: 1) }
    guard isPropertySettable(AudioObjectID(dev), &addr) else { throw NSError(domain: "devvol", code: 2) }

    var v = scalar
    let size = UInt32(MemoryLayout<Float32>.size)
    let s = AudioObjectSetPropertyData(AudioObjectID(dev), &addr, 0, nil, size, &v)
    if s != noErr { throw NSError(domain: "devvol", code: 3) }
  }

  private func setVolumeChannel(_ dev: AudioDeviceID, channel: UInt32, scalar: Float32) throws {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                          mScope: kAudioDevicePropertyScopeOutput,
                                          mElement: channel)
    guard hasProperty(AudioObjectID(dev), &addr) else { throw NSError(domain: "devvol", code: 10) }
    guard isPropertySettable(AudioObjectID(dev), &addr) else { throw NSError(domain: "devvol", code: 11) }

    var v = scalar
    let size = UInt32(MemoryLayout<Float32>.size)
    let s = AudioObjectSetPropertyData(AudioObjectID(dev), &addr, 0, nil, size, &v)
    if s != noErr { throw NSError(domain: "devvol", code: 12) }
  }
}
