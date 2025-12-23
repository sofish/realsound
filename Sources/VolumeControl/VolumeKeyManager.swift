import Foundation
import IOKit.hid

protocol VolumeKeyDelegate: AnyObject {
    func volumeKeyDidChangeVolume(_ delta: Int)
    func volumeKeyDidToggleMute()
}

final class VolumeKeyManager {
    private var hidManager: IOHIDManager?
    private var masterVolume: Int = 50
    private var lastNonMuteVolume: Int = 50
    private let step: Int
    private weak var delegate: VolumeKeyDelegate?
    private var isStarting = false

    init(step: Int = 2, delegate: VolumeKeyDelegate? = nil) {
        self.step = max(1, step)
        self.delegate = delegate
    }

    func start() {
        guard !isStarting else { return }
        isStarting = true

        // Delay to ensure we're on main thread with active runloop
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.startInternal()
        }
    }

    private func startInternal() {
        guard hidManager == nil else { return }

        hidManager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        guard let hidManager = hidManager else {
            print("[VolumeKeyManager] Failed to create IOHIDManager")
            return
        }

        // Match Consumer Control devices (media keys)
        let matching: [[String: Any]] = [
            [
                kIOHIDDeviceUsagePageKey as String: kHIDPage_Consumer,
                kIOHIDDeviceUsageKey as String: kHIDUsage_Csmr_ConsumerControl
            ],
            [
                kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
                kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard
            ]
        ]

        IOHIDManagerSetDeviceMatchingMultiple(hidManager, matching as CFArray)

        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        IOHIDManagerRegisterInputValueCallback(hidManager, { ctx, _, _, value in
            guard let ctx else { return }
            let me = Unmanaged<VolumeKeyManager>.fromOpaque(ctx).takeUnretainedValue()
            me.handle(value: value)
        }, context)

        // Schedule with runloop first before opening
        IOHIDManagerScheduleWithRunLoop(hidManager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

        let openStatus = IOHIDManagerOpen(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
        if openStatus != kIOReturnSuccess {
            print("[VolumeKeyManager] IOHIDManagerOpen failed: \(openStatus)")
            print("[VolumeKeyManager] Make sure Terminal has Input Monitoring permission in System Settings")
            self.hidManager = nil
        } else {
            print("[VolumeKeyManager] Successfully listening for volume keys (step=\(step))")
        }
    }

    func stop() {
        guard let hidManager = hidManager else { return }
        IOHIDManagerUnscheduleFromRunLoop(hidManager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.hidManager = nil
    }

    private func handle(value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)

        // Only interested in Consumer page events
        if usagePage != kHIDPage_Consumer { return }

        let intValue = IOHIDValueGetIntegerValue(value)
        let isPressed = (intValue != 0)
        if !isPressed { return } // act on press only

        switch usage {
        case UInt32(kHIDUsage_Csmr_VolumeIncrement):
            delegate?.volumeKeyDidChangeVolume(step)
        case UInt32(kHIDUsage_Csmr_VolumeDecrement):
            delegate?.volumeKeyDidChangeVolume(-step)
        case UInt32(kHIDUsage_Csmr_Mute):
            delegate?.volumeKeyDidToggleMute()
        default:
            break
        }
    }

    deinit {
        stop()
    }
}
