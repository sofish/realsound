import AppKit
import XCTest
@testable import RealSound

final class FakeVolumeKeys: VolumeKeyListener {
  var pressed: ((LevelAction) -> Void)?
  var hasAccess = false
  var failure: AudioFailure?
  var requests = 0
  var starts = 0
  var stops = 0

  func requestAccess() { requests += 1 }
  func start() throws {
    starts += 1
    if let failure { throw failure }
  }
  func stop() { stops += 1 }
}

final class VolumeKeyTests: XCTestCase {
  private let suite = "RealSoundTests.\(UUID().uuidString)"
  private lazy var defaults = UserDefaults(suiteName: suite)!
  private let keys = FakeVolumeKeys()

  override func tearDown() {
    defaults.removePersistentDomain(forName: suite)
    super.tearDown()
  }

  @MainActor
  func testTranslatedVolumeEventsAndRepeats() async throws {
    // Round-trip in memory through the same CGEvent to NSEvent bridge as the listener.
    func decode(_ data: Int, type: NSEvent.EventType = .systemDefined,
                subtype: Int16 = 8) throws -> LevelAction? {
      let event = try XCTUnwrap(NSEvent.otherEvent(
        with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, subtype: subtype, data1: data, data2: -1))
      let cgEvent = try XCTUnwrap(event.cgEvent)
      return VolumeKeys.action(for: try XCTUnwrap(NSEvent(cgEvent: cgEvent)))
    }
    XCTAssertEqual(try decode(0x00000a00), .step(2))
    XCTAssertEqual(try decode(0x00010a00), .step(-2))
    XCTAssertEqual(try decode(0x00010a01), .step(-2))
    XCTAssertEqual(try decode(0x00070a00), .toggleMute)
    XCTAssertNil(try decode(0x00070a01)) // held mute
    XCTAssertNil(try decode(0x00000b00)) // release
    XCTAssertNil(try decode(0x00100a00)) // play/pause
    XCTAssertNil(try decode(0x00000a00, subtype: 7))
    XCTAssertNil(try decode(0x00000a00, type: .applicationDefined))
  }

  @MainActor
  func testExistingPermissionStillRequiresOptInAndRespectsOptOut() async {
    keys.hasAccess = true
    defaults.set("Multi-Output Device", forKey: "selectedGroup")
    let mixer = Mixer(keys: keys, defaults: defaults)
    mixer.refresh()
    XCTAssertEqual(mixer.keyStatus, .off)
    XCTAssertEqual(keys.starts, 0)
    mixer.enableKeys(true)
    XCTAssertEqual(mixer.keyStatus, .listening)
    XCTAssertEqual(keys.requests, 0)
    mixer.enableKeys(false)
    mixer.refresh()
    XCTAssertEqual(keys.stops, 1)
    XCTAssertEqual(Mixer(keys: keys, defaults: defaults).keyStatus, .off)
    XCTAssertEqual(keys.starts, 1)
  }

  @MainActor
  func testPendingApprovalSurvivesRelaunchAndRecoversWithoutAnotherPrompt() async {
    do {
      let mixer = Mixer(keys: keys, defaults: defaults)
      mixer.enableKeys(true)
      XCTAssertTrue(defaults.bool(forKey: "volumeKeys"))
      XCTAssertEqual(mixer.keyStatus, .needsPermission)
      XCTAssertEqual(keys.requests, 1)
    }
    let restored = Mixer(keys: keys, defaults: defaults)
    XCTAssertTrue(restored.keysEnabled)
    restored.refresh()
    XCTAssertEqual(keys.starts, 0)
    keys.hasAccess = true
    restored.refresh()
    restored.refresh()
    XCTAssertEqual(restored.keyStatus, .listening)
    XCTAssertEqual(keys.starts, 1)
    XCTAssertEqual(keys.requests, 1)
    keys.hasAccess = false
    restored.refresh()
    XCTAssertEqual(restored.keyStatus, .needsPermission)
    XCTAssertEqual(keys.stops, 1)
    XCTAssertTrue(defaults.bool(forKey: "volumeKeys"))
  }

  @MainActor
  func testApprovalWhilePanelIsClosedStartsOnlyIfStillRequested() async throws {
    let mixer = Mixer(keys: keys, defaults: defaults)
    mixer.enableKeys(true)
    let otherKeys = FakeVolumeKeys()
    let cancelled = Mixer(keys: otherKeys, defaults: defaults)
    cancelled.enableKeys(true)
    cancelled.enableKeys(false)
    keys.hasAccess = true
    otherKeys.hasAccess = true
    for _ in 0..<40 where mixer.keyStatus == .needsPermission {
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTAssertEqual(mixer.keyStatus, .listening)
    XCTAssertEqual(keys.starts, 1)
    XCTAssertEqual(cancelled.keyStatus, .off)
    XCTAssertEqual(otherKeys.starts, 0)
  }

  @MainActor
  func testListenerFailureKeepsPreferenceAndAllowsRetry() async {
    defaults.set(true, forKey: "volumeKeys")
    keys.hasAccess = true
    keys.failure = AudioFailure("Unavailable")
    let mixer = Mixer(keys: keys, defaults: defaults)
    XCTAssertEqual(mixer.keyStatus, .failed("Unavailable"))
    XCTAssertTrue(defaults.bool(forKey: "volumeKeys"))
    mixer.refresh()
    XCTAssertEqual(keys.starts, 1)
    keys.failure = nil
    mixer.enableKeys(true)
    XCTAssertEqual(mixer.keyStatus, .listening)
    XCTAssertEqual(keys.starts, 2)
    XCTAssertEqual(keys.requests, 0)
  }
}
