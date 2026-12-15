import CoreAudio
import XCTest
@testable import RealSound

private let left = Output(id: "one", object: 5, name: "First", level: 0.3)
private let right = Output(id: "two", object: 6, name: "Second", level: 0.6)
private let third = Output(id: "three", object: 7, name: "Third", level: 0.25)

private func pair() -> GroupDraft {
  var draft = GroupDraft()
  draft.name = " Studio "
  draft.toggle(left.id)
  draft.toggle(right.id)
  return draft
}

private final class FakeHAL: AudioBackend {
  var state = AudioState(outputs: [left, right, third], defaultUID: left.id)
  var data = [String: Any]()
  var ignoreSelection = false
  var disconnectDuringSwitch = false
  var omitLastMember = false
  var writes = 0
  var removes = 0
  var selects = 0

  func snapshot() -> AudioState { state }
  func configuration(_ item: Output) -> [String: Any] { data }

  func create(_ configuration: [String: Any]) throws -> AudioObjectID {
    let output = Output(id: try XCTUnwrap(configuration[kAudioAggregateDeviceUIDKey] as? String),
                        object: 99, name: "New", aggregate: true)
    try update(output, configuration)
    return output.object
  }

  func update(_ item: Output, _ configuration: [String: Any]) throws {
    writes += 1
    data = configuration
    let output = Output(id: item.id, object: item.object,
                        name: try XCTUnwrap(data[kAudioAggregateDeviceNameKey] as? String), aggregate: true)
    let entries = try XCTUnwrap(data[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]])
    let members = try entries.map { entry in
      let uid = try XCTUnwrap(entry[kAudioSubDeviceUIDKey] as? String)
      return Member(id: uid, name: state.output(uid)?.name ?? uid,
                    drift: entry[kAudioSubDeviceDriftCompensationKey] as? Int == 1)
    }
    var active = Set(members.map(\.id))
    if omitLastMember, let last = members.last { active.remove(last.id) }
    state.outputs.removeAll { $0.id == item.id }
    state.outputs.append(output)
    state.groups = [MultiOutput(device: output, members: members,
                                primary: data[kAudioAggregateDeviceMainSubDeviceKey] as? String,
                                active: active)]
  }

  func remove(_ item: Output) {
    removes += 1
    state.groups.removeAll { $0.id == item.id }
    state.outputs.removeAll { $0.id == item.id }
  }

  func select(_ item: Output) {
    selects += 1
    if !ignoreSelection { state.defaultUID = item.id }
    if disconnectDuringSwitch && item.aggregate { state.groups[0].active.remove(right.id) }
  }
}

final class RoutingTests: XCTestCase {
  private var backend = FakeHAL()
  private var routing: Routing { Routing(backend: backend, timeout: 0) }

  func testRealStackedDescriptionWithClockAndDrift() throws {
    var draft = pair()
    draft.primary = right.id
    try routing.save(draft, activate: true)
    let group = try XCTUnwrap(backend.state.currentGroup)
    XCTAssertTrue(HAL.isMultiOutput(backend.data))
    XCTAssertEqual(group.device.name, "Studio")
    XCTAssertEqual(group.primary, right.id)
    XCTAssertEqual(group.members.map(\.id), ["two", "one"])
    XCTAssertEqual(group.members.map(\.drift), [false, true])
    XCTAssertEqual(backend.data[kAudioAggregateDeviceIsPrivateKey] as? Int, 0)
    XCTAssertNotEqual(pair().uid, draft.uid)
  }

  func testRejectsOrdinaryPrivateAndTappedAggregates() {
    XCTAssertFalse(HAL.isMultiOutput([:]))
    XCTAssertFalse(HAL.isMultiOutput([kAudioAggregateDeviceIsStackedKey: 0]))
    XCTAssertFalse(HAL.isMultiOutput([kAudioAggregateDeviceIsStackedKey: 1,
                                      kAudioAggregateDeviceIsPrivateKey: 1]))
    XCTAssertFalse(HAL.isMultiOutput([kAudioAggregateDeviceIsStackedKey: 1,
                                      kAudioAggregateDeviceTapListKey: ["tap"]]))
  }

  func testInvalidDraftNeverWrites() {
    var draft = pair()
    for invalid in [[], [left.id], [left.id, left.id], [left.id, "unplugged"]] {
      draft.members = invalid
      XCTAssertThrowsError(try routing.save(draft, activate: true))
    }
    draft = pair()
    draft.name = "  "
    XCTAssertThrowsError(try routing.save(draft, activate: true))
    draft.name = " first "
    XCTAssertThrowsError(try routing.save(draft, activate: true))
    draft.name = "Desk"
    draft.primary = "missing"
    XCTAssertThrowsError(try routing.save(draft, activate: true))
    XCTAssertEqual(backend.writes, 0)
    XCTAssertEqual(backend.selects, 0)
  }

  func testUncheckingPrimaryAndRejectingNestedAggregate() throws {
    var draft = pair()
    draft.toggle(left.id)
    XCTAssertEqual(draft.primary, right.id)
    let original = pair()
    try routing.save(original, activate: false)
    draft.toggle(original.uid)
    draft.name = "Other"
    XCTAssertNotNil(draft.problem(in: backend.state))
  }

  func testIncompleteCreationRollsBackOnlyNewDevice() {
    backend.omitLastMember = true
    XCTAssertThrowsError(try routing.save(pair(), activate: true))
    XCTAssertEqual(backend.removes, 1)
    XCTAssertTrue(backend.state.groups.isEmpty)
    XCTAssertEqual(backend.state.defaultUID, left.id)
    XCTAssertEqual(backend.selects, 0)
  }

  func testFailedSwitchKeepsVerifiedDeviceAndActualRoute() {
    backend.ignoreSelection = true
    let draft = pair()
    XCTAssertThrowsError(try routing.save(draft, activate: true)) { XCTAssertTrue($0 is SavedButInactive) }
    XCTAssertEqual(backend.state.defaultUID, left.id)
    XCTAssertEqual(backend.state.groups.first?.id, draft.uid)
    XCTAssertThrowsError(try routing.save(draft, activate: true))
    XCTAssertEqual(backend.writes, 1)
  }

  func testDeviceLossDuringSwitchRestoresPreviousRoute() throws {
    let draft = pair()
    try routing.save(draft, activate: false)
    backend.disconnectDuringSwitch = true
    XCTAssertThrowsError(try routing.select(draft.uid))
    XCTAssertEqual(backend.state.defaultUID, left.id)
    XCTAssertEqual(backend.selects, 2)
  }

  func testEditPreservesIdentityMetadataAndCurrentOutput() throws {
    try routing.save(pair(), activate: false)
    let group = try XCTUnwrap(backend.state.groups.first)
    var edit = GroupDraft(group: group)
    var parts = try XCTUnwrap(backend.data[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]])
    parts[1][kAudioSubDeviceExtraOutputLatencyKey] = 127
    parts[1][kAudioSubDeviceDriftCompensationKey] = 0
    backend.data[kAudioAggregateDeviceSubDeviceListKey] = parts
    edit.name = "Desk"
    edit.toggle(third.id)
    try routing.save(edit, activate: false)
    let live = try XCTUnwrap(backend.state.groups.first)
    XCTAssertEqual(live.device.object, group.device.object)
    XCTAssertEqual(live.id, group.id)
    XCTAssertEqual(live.members.map(\.drift), [false, false, true])
    XCTAssertEqual(backend.state.defaultUID, left.id)
    let newParts = try XCTUnwrap(backend.data[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]])
    XCTAssertEqual(newParts[1][kAudioSubDeviceExtraOutputLatencyKey] as? Int, 127)
    XCTAssertEqual(backend.removes, 0)
  }

  func testStaleEditorCannotOverwriteExternalChanges() throws {
    try routing.save(pair(), activate: false)
    let original = try XCTUnwrap(backend.state.groups.first)
    var stale = GroupDraft(group: original)
    stale.name = "Stale"
    backend.state.groups[0].primary = right.id
    XCTAssertThrowsError(try routing.save(stale, activate: false))
    XCTAssertThrowsError(try routing.remove(original))
    XCTAssertEqual(backend.writes, 1)
    XCTAssertEqual(backend.removes, 0)
  }

  func testIncompleteEditRestoresPriorCompositionWithoutDeletion() throws {
    try routing.save(pair(), activate: false)
    let original = try XCTUnwrap(backend.state.groups.first)
    var edit = GroupDraft(group: original)
    edit.toggle(third.id)
    backend.omitLastMember = true
    XCTAssertThrowsError(try routing.save(edit, activate: false))
    XCTAssertTrue(original.sameConfiguration(as: try XCTUnwrap(backend.state.groups.first)))
    XCTAssertEqual(backend.writes, 3)
    XCTAssertEqual(backend.removes, 0)
  }

  func testOfflineMemberIsRetainedButNotRouted() throws {
    try routing.save(pair(), activate: false)
    backend.state.groups[0].active.remove(right.id)
    let live = try XCTUnwrap(backend.state.groups.first)
    XCTAssertEqual(live.members.count, 2)
    XCTAssertEqual(backend.state.connected(live), [left])
    XCTAssertThrowsError(try routing.select(live.id))
    XCTAssertEqual(backend.selects, 0)
  }

  func testDuplicateExternalMemberCannotBeMixedTwiceOrActivated() throws {
    try routing.save(pair(), activate: true)
    let first = try XCTUnwrap(backend.state.currentGroup?.members.first)
    backend.state.groups[0].members.append(first)
    XCTAssertEqual(backend.state.volumeTargets, [left, right])
    let live = try XCTUnwrap(backend.state.currentGroup)
    XCTAssertFalse(backend.state.ready(live))
    try routing.select(left.id)
    XCTAssertThrowsError(try routing.select(live.id))
  }

  func testDeletionChecksAllDefaultRoles() throws {
    try routing.save(pair(), activate: true)
    let group = try XCTUnwrap(backend.state.currentGroup)
    XCTAssertThrowsError(try routing.remove(group))
    try routing.select(left.id)
    backend.state.effectsUID = group.id
    XCTAssertThrowsError(try routing.remove(group))
    backend.state.effectsUID = nil
    backend.state.inputUID = group.id
    XCTAssertThrowsError(try routing.remove(group))
    backend.state.inputUID = nil
    try routing.remove(group)
    XCTAssertEqual(backend.removes, 1)
  }

  func testMasterExcludesVirtualAndFixedOutputsAndFollowsCurrentDevice() throws {
    backend.state.outputs[1].transport = kAudioDeviceTransportTypeVirtual
    backend.state.outputs[2].level = nil
    var group = pair()
    group.toggle(third.id)
    try routing.save(group, activate: true)
    XCTAssertEqual(backend.state.volume, 30)
    XCTAssertEqual(backend.state.volumeTargets, [left])
    XCTAssertTrue(backend.state.supportsVolumeKeys)
    backend.state.groups[0].active.remove(left.id)
    XCTAssertFalse(backend.state.supportsVolumeKeys)
    try routing.select(right.id)
    XCTAssertNil(backend.state.currentGroup)
    XCTAssertEqual(backend.state.volume, 60)
    XCTAssertFalse(backend.state.supportsVolumeKeys)
  }

  func testRelativeMixMuteRestoreAndClamp() throws {
    var mix = Mix()
    let levels = mix.levels(.set(40), route: "pair", targets: [left, right])
    XCTAssertEqual(try XCTUnwrap(levels[left.id]), 0.2, accuracy: 0.001)
    XCTAssertEqual(try XCTUnwrap(levels[right.id]), 0.4, accuracy: 0.001)
    let muted = mix.levels(.toggleMute, route: "pair", targets: [left, right])
    XCTAssertEqual(muted, [left.id: 0, right.id: 0])
    let zero = [left, right].map { item -> Output in var copy = item; copy.level = 0; return copy }
    let restored = mix.levels(.toggleMute, route: "pair", targets: zero)
    XCTAssertEqual(restored, [left.id: 0.3, right.id: 0.6])
    XCTAssertEqual(mix.levels(.step(200), route: "pair", targets: zero)[right.id], 1)
    XCTAssertEqual(mix.levels(.step(-200), route: "pair", targets: [left, right])[left.id], 0)
  }
}
