import SwiftUI
import XCTest
@testable import RealSound

final class PanelTests: XCTestCase {
  @MainActor
  func testPanelStaysUnderStatusItemWhenContentShrinks() async throws {
    _ = NSApplication.shared
    let anchor = NSRect(x: 900, y: 800, width: 60, height: 32)
    let screen = NSRect(x: 0, y: 0, width: 1024, height: 800)
    let mixer = Mixer()
    let panel = OutputPanel(anchor: anchor, visibleFrame: screen, mixer: mixer)
    defer { panel.close() }
    for height in [536, 441, 469, 441] {
      panel.fit(NSSize(width: 376, height: height))
      XCTAssertEqual(panel.frame.maxY, anchor.minY)
      XCTAssertEqual(panel.frame.height, CGFloat(height))
      XCTAssertLessThanOrEqual(panel.frame.maxX, screen.maxX)
    }
  }

  @MainActor
  func testDismissedEditorKeepsItsOwnBindings() async throws {
    let mixer = Mixer()
    mixer.edit()
    let name = Bindable(try XCTUnwrap(mixer.editor)).draft.name
    name.wrappedValue = "Studio"
    mixer.editor = nil
    XCTAssertEqual(name.wrappedValue, "Studio")
    mixer.edit()
    name.wrappedValue = "Late field update"
    XCTAssertEqual(mixer.editor?.draft.name, "")
  }

  @MainActor
  func testPanelLayout() async throws {
    let path = ProcessInfo.processInfo.environment["REALSOUND_PREVIEWS"]
    try XCTSkipIf(path == nil)
    let directory = URL(fileURLWithPath: try XCTUnwrap(path))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    _ = NSApplication.shared
    let suite = "RealSoundPreviews.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let keys = FakeVolumeKeys()
    let mixer = Mixer(keys: keys, defaults: defaults)
    for _ in 0..<40 where mixer.loading { try await Task.sleep(for: .milliseconds(50)) }
    XCTAssertFalse(mixer.loading)
    let panel = Panel(mixer: mixer).background(Color(nsColor: .windowBackgroundColor))
    let view = NSHostingView(rootView: panel)
    let host = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    host.contentView = view
    func snapshot(_ name: String, dark: Bool = false) async throws {
      host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      try await Task.sleep(for: .milliseconds(120))
      host.setContentSize(view.fittingSize)
      view.layoutSubtreeIfNeeded()
      let bounds = view.bounds
      XCTAssertEqual(bounds.width, 376, accuracy: 1)
      XCTAssertLessThan(bounds.height, 650)
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: bounds))
      view.cacheDisplay(in: bounds, to: bitmap)
      let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      try data.write(to: directory.appendingPathComponent("\(name).png"))
    }
    try await snapshot("02-output")
    try await snapshot("03-dark", dark: true)
    mixer.enableKeys(true)
    try await snapshot("keys-permission")
    keys.hasAccess = true
    mixer.refresh()
    try await snapshot("keys-listening")
    mixer.enableKeys(false)
    var new = GroupDraft()
    new.name = "Studio"
    for item in mixer.state.speakers.filter({ !$0.virtual }).prefix(2) { new.toggle(item.id) }
    mixer.editor = EditingSession(new)
    try await snapshot("04-new")
    mixer.editor = nil
    try await snapshot("after-cancel")
    if let group = mixer.state.currentGroup {
      mixer.edit(group)
      try await snapshot("05-edit", dark: true)
      mixer.editor = nil
      try await snapshot("after-edit-cancel")
    }
  }
}
