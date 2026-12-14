import CoreAudio
import XCTest
@testable import RealSound

/// Opt-in test. Mirror the current idle route and always leave the user's device intact.
final class LiveAudioTests: XCTestCase {
  @MainActor
  func testMixerFollowsEditsOutsideRealSound() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["REALSOUND_LIVE"] == "1")
    let mixer = Mixer()
    func wait(_ condition: () -> Bool) async throws {
      for _ in 0..<100 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(50))
      }
      throw AudioFailure(mixer.message ?? "The menu did not receive the system update.")
    }
    try await wait { !mixer.loading }
    let original = try XCTUnwrap(mixer.state.currentGroup)
    try XCTSkipUnless(mixer.state.ready(original))
    var draft = GroupDraft()
    draft.name = "RealSound sync \(UUID().uuidString.prefix(6))"
    draft.members = Array(original.members.prefix(2).map(\.id))
    draft.primary = draft.members[0]
    defer {
      do {
        if let test = try HAL.snapshot().group(draft.uid) { try Routing().remove(test) }
      } catch { XCTFail(error.localizedDescription) }
    }
    mixer.editor = EditingSession(draft)
    mixer.run(.save(draft, activate: false))
    try await wait { !mixer.busy }
    XCTAssertNil(mixer.message)
    XCTAssertNil(mixer.editor)
    let created = try XCTUnwrap(mixer.state.group(draft.uid))
    let changedName = draft.title + " renamed"
    try Property(created.device.object, kAudioObjectPropertyName)
      .writeObject(changedName as CFString, "External rename")
    // No view, polling timer or manual refresh. The engine must receive the property event.
    try await wait { mixer.state.group(draft.uid)?.device.name == changedName }
    let renamed = try XCTUnwrap(mixer.state.group(draft.uid))
    var external = GroupDraft(group: renamed)
    external.primary = external.members[1]
    external.members = original.members.map(\.id)
    try CoreAudioBackend().update(renamed.device, external.configuration())
    try await wait {
      guard let changed = mixer.state.group(draft.uid) else { return false }
      return external.matches(changed) && mixer.state.ready(changed)
    }
    try Routing().remove(try XCTUnwrap(mixer.state.group(draft.uid)))
    try await wait { mixer.state.output(draft.uid) == nil }
    XCTAssertEqual(mixer.state.currentGroup, original)
    print("Mixer received external rename, primary, membership and removal events.")
  }

  func testIdleMultiOutputRoundTrip() throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["REALSOUND_LIVE"] == "1")
    let routing = Routing()
    let initial = try HAL.snapshot()
    let original = try XCTUnwrap(initial.currentGroup)
    try XCTSkipUnless(initial.ready(original) && original.members.count >= 2)
    func idle() -> Bool {
      ([original.device] + initial.connected(original)).allSatisfy {
        Property($0.object, kAudioDevicePropertyDeviceIsRunningSomewhere).number == 0
      }
    }
    try XCTSkipUnless(idle(), "Current route is playing audio")
    let observed = DispatchSemaphore(value: 0)
    let observer = AudioObserver(queue: DispatchQueue(label: "test.hal.events")) { observed.signal() }
    observer.observe(initial)
    var draft = GroupDraft()
    draft.name = "RealSound check \(UUID().uuidString.prefix(6))"
    draft.members = Array(original.members.prefix(2).map(\.id))
    draft.primary = draft.members[0]
    defer {
      do {
        let now = try HAL.snapshot()
        if now.defaultUID == draft.uid { try routing.select(original.id) }
        if let leftover = try HAL.snapshot().group(draft.uid) { try routing.remove(leftover) }
        let final = try HAL.snapshot()
        XCTAssertNil(final.output(draft.uid))
        XCTAssertEqual(final.defaultUID, initial.defaultUID)
        XCTAssertEqual(final.effectsUID, initial.effectsUID)
        XCTAssertEqual(final.inputUID, initial.inputUID)
        XCTAssertEqual(final.currentGroup, original)
        XCTAssertEqual(final.speakers, initial.speakers)
        print("Restored original route and verified output levels.")
      } catch { XCTFail("Could not restore: \(error)") }
    }
    try routing.save(draft, activate: false)
    XCTAssertEqual(observed.wait(timeout: .now() + 2), .success)
    let created = try XCTUnwrap(HAL.snapshot().group(draft.uid))
    XCTAssertEqual(created.device.channels, initial.output(draft.primary)?.channels)
    XCTAssertEqual(created.members.map(\.drift), [false, true])
    XCTAssertEqual(created.active, Set(draft.members))
    print("Created \(created.device.channels)-channel multi-output with \(created.active.count) active members.")
    var edit = GroupDraft(group: created)
    edit.name += " edited"
    edit.members = original.members.map(\.id)
    edit.primary = edit.members[1]
    try routing.save(edit, activate: false)
    let edited = try XCTUnwrap(HAL.snapshot().group(draft.uid))
    XCTAssertEqual(edited.device.object, created.device.object)
    XCTAssertEqual(edited.primary, edit.primary)
    XCTAssertEqual(edited.active, Set(edit.members))
    XCTAssertEqual(edited.device.name, edit.title)
    XCTAssertEqual(edited.device.channels, initial.output(edit.primary)?.channels)
    print("Edited in place, \(edited.active.count) active members, \(edited.device.channels) channels.")
    var match = GroupDraft(group: edited)
    match.primary = try XCTUnwrap(original.primary)
    try routing.save(match, activate: false)
    let live = try HAL.snapshot()
    XCTAssertEqual(live.defaultUID, original.id)
    if ProcessInfo.processInfo.environment["REALSOUND_SWITCH"] == "1" {
      try XCTSkipUnless(idle() && live.defaultUID == original.id)
      try routing.select(draft.uid)
      XCTAssertEqual(try HAL.snapshot().defaultUID, draft.uid)
      print("Confirmed default output switched to temporary group.")
    }
    let test = try XCTUnwrap(HAL.snapshot().group(draft.uid))
    let devices = [test.device] + live.connected(test)
    try TestSound.play(on: test.device, silent: true) {
      try routing.wait(for: "silent playback") { _ in
        devices.allSatisfy { Property($0.object, kAudioDevicePropertyDeviceIsRunningSomewhere).number == 1 }
      }
      print("During silent audio I/O, running: \(devices.map(\.name))")
    }
    withExtendedLifetime(observer) {}
  }
}
