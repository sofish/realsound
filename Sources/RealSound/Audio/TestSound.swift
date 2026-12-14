import AudioToolbox
import Foundation

/// Target a specific Core Audio UID. Auditioning one speaker never moves system playback.
enum TestSound {
  static func play(on device: Output, silent: Bool = false, started: () throws -> Void = {}) throws {
    try HAL.require(device)
    let rate = 48_000.0
    let frames = Int(rate * 0.65)
    let bytes = UInt32(frames * 4)
    var format = AudioStreamBasicDescription(
      mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
      mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2,
      mBitsPerChannel: 16, mReserved: 0)
    let drained = DispatchSemaphore(value: 0)
    var ref: AudioQueueRef?
    try check(AudioQueueNewOutputWithDispatchQueue(&ref, &format, 0, .global()) { _, _ in
      drained.signal()
    }, "Prepare test sound")
    guard let queue = ref else { throw AudioFailure("Couldn’t start playback.") }
    defer { AudioQueueDispose(queue, true) }

    let uid = device.id as CFString
    var target = Unmanaged.passUnretained(uid)
    let size = UInt32(MemoryLayout.size(ofValue: target))
    try withExtendedLifetime(uid) {
      try check(AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice, &target, size),
                "Route test to \(device.name)")
    }
    var refBuffer: AudioQueueBufferRef?
    try check(AudioQueueAllocateBuffer(queue, bytes, &refBuffer), "Allocate test sound")
    guard let buffer = refBuffer else { throw AudioFailure("Couldn’t allocate test sound.") }
    let samples = buffer.pointee.mAudioData.bindMemory(to: Int16.self, capacity: frames * 2)
    for i in 0..<frames {
      let t = Double(i) / rate
      let phase = 2 * Double.pi * t
      let envelope = min(t * 60, 1) * exp(-6 * t) * min((0.65 - t) * 25, 1)
      let tone = sin(phase * 523.25) + 0.38 * sin(phase * 784)
      let value: Int16 = silent ? 0 : Int16(2_000 * tone * envelope)
      samples[2 * i] = value
      samples[2 * i + 1] = value
    }
    buffer.pointee.mAudioDataByteSize = bytes
    try check(AudioQueueEnqueueBuffer(queue, buffer, 0, nil), "Queue test sound")
    try check(AudioQueueStart(queue, nil), "Start test sound on \(device.name)")
    try started()
    guard drained.wait(timeout: .now() + 3) == .success else {
      throw AudioFailure("Playback timed out on \(device.name).")
    }
    try check(AudioQueueStop(queue, false), "Finish playback")
    var running: UInt32 = 1
    var count = UInt32(MemoryLayout.size(ofValue: running))
    let deadline = DispatchTime.now() + 2
    while running != 0 {
      try check(AudioQueueGetProperty(queue, kAudioQueueProperty_IsRunning, &running, &count),
                "Check playback")
      guard DispatchTime.now() < deadline else { throw AudioFailure("Playback didn’t finish.") }
      if running != 0 { Thread.sleep(forTimeInterval: 0.02) }
    }
  }
}
