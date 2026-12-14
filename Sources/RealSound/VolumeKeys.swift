import CoreGraphics
import IOKit.hid

/// Listen only for the three consumer controls. Never seize a keyboard or suppress system keys.
final class VolumeKeys {
  private var manager: IOHIDManager?
  var pressed: ((LevelAction) -> Void)?
  var listening: Bool { manager != nil }

  func start() throws {
    guard manager == nil else { return }
    guard CGPreflightListenEventAccess() else {
      throw AudioFailure("Allow RealSound in Privacy & Security → Input Monitoring, then reopen RealSound.")
    }
    let hid = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    let devices: [[String: Int]] = [
      [kIOHIDDeviceUsagePageKey: kHIDPage_Consumer, kIOHIDDeviceUsageKey: kHIDUsage_Csmr_ConsumerControl],
      [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard]
    ]
    IOHIDManagerSetDeviceMatchingMultiple(hid, devices as CFArray)
    let usages = [kHIDUsage_Csmr_VolumeIncrement, kHIDUsage_Csmr_VolumeDecrement, kHIDUsage_Csmr_Mute]
    let elements = usages.map { [kIOHIDElementUsagePageKey: kHIDPage_Consumer, kIOHIDElementUsageKey: $0] }
    IOHIDManagerSetInputValueMatchingMultiple(hid, elements as CFArray)
    IOHIDManagerRegisterInputValueCallback(hid, { pointer, _, _, value in
      guard let pointer, IOHIDValueGetIntegerValue(value) > 0 else { return }
      let element = IOHIDValueGetElement(value)
      guard IOHIDElementGetUsagePage(element) == kHIDPage_Consumer else { return }
      let keys = Unmanaged<VolumeKeys>.fromOpaque(pointer).takeUnretainedValue()
      switch Int(IOHIDElementGetUsage(element)) {
      case kHIDUsage_Csmr_VolumeIncrement: keys.pressed?(.step(2))
      case kHIDUsage_Csmr_VolumeDecrement: keys.pressed?(.step(-2))
      case kHIDUsage_Csmr_Mute: keys.pressed?(.toggleMute)
      default: break
      }
    }, Unmanaged.passUnretained(self).toOpaque())
    manager = hid
    IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    let status = IOHIDManagerOpen(hid, 0)
    if status != kIOReturnSuccess {
      stop()
      throw AudioFailure("Couldn’t listen for volume keys (\(status)). Check Input Monitoring.")
    }
  }

  func stop() {
    guard let manager else { return }
    IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    IOHIDManagerClose(manager, 0)
    self.manager = nil
  }

  deinit { stop() }
}
