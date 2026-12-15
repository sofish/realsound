import AppKit
import IOKit.hidsystem

enum VolumeKeyStatus: Equatable {
  case off, needsPermission, listening
  case failed(String)
}

protocol VolumeKeyListener: AnyObject {
  var pressed: ((LevelAction) -> Void)? { get set }
  var hasAccess: Bool { get }
  func requestAccess()
  func start() throws
  func stop()
}

/// Apple keyboards can expose function keys that macOS translates into media keys.
/// Observe the translated events once, without suppressing them or subscribing to typing.
final class VolumeKeys: VolumeKeyListener {
  private var tap: CFMachPort?
  var pressed: ((LevelAction) -> Void)?
  var hasAccess: Bool { CGPreflightListenEventAccess() }

  func requestAccess() { _ = CGRequestListenEventAccess() }

  static func action(for event: NSEvent) -> LevelAction? {
    guard event.type == .systemDefined, event.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS
    else { return nil }
    // data1 packs the key type in the upper word, then the transition and repeat flag.
    let data = event.data1
    guard (data >> 8) & 0xff == NX_KEYDOWN else { return nil }
    switch Int32((data >> 16) & 0xffff) {
    case NX_KEYTYPE_SOUND_UP: return .step(2)
    case NX_KEYTYPE_SOUND_DOWN: return .step(-2)
    case NX_KEYTYPE_MUTE where data & 1 == 0: return .toggleMute
    default: return nil
    }
  }

  func start() throws {
    guard tap == nil else { return }
    let mask = CGEventMask(NSEvent.EventTypeMask.systemDefined.rawValue)
    guard let port = CGEvent.tapCreate(
      tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
      eventsOfInterest: mask, callback: { _, type, event, pointer in
        guard let pointer else { return Unmanaged.passUnretained(event) }
        let keys = Unmanaged<VolumeKeys>.fromOpaque(pointer).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
          if let tap = keys.tap, keys.hasAccess { CGEvent.tapEnable(tap: tap, enable: true) }
        } else if let translated = NSEvent(cgEvent: event), let action = VolumeKeys.action(for: translated) {
          keys.pressed?(action)
        }
        return Unmanaged.passUnretained(event)
      }, userInfo: Unmanaged.passUnretained(self).toOpaque()
    ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
      throw AudioFailure("Couldn’t listen for volume keys. Check Input Monitoring.")
    }
    tap = port
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
  }

  func stop() {
    if let tap { CFMachPortInvalidate(tap) }
    tap = nil
  }

  deinit { stop() }
}
