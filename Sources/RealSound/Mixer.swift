import AppKit
import ServiceManagement
import SwiftUI

/// Fields can receive a last update after dismissal. Bind them to their own session,
/// so they neither unwrap a cleared optional nor write into a subsequent editor.
@Observable
final class EditingSession {
  var draft: GroupDraft

  init(_ draft: GroupDraft) { self.draft = draft }
}

@MainActor
final class Mixer: ObservableObject {
  @Published private(set) var state = AudioState()
  @Published private(set) var busy = false
  @Published private(set) var loading = true
  @Published var message: String?
  @Published var editor: EditingSession?
  @Published var removing: MultiOutput?
  @Published private(set) var keyStatus: VolumeKeyStatus = .off
  var keysEnabled: Bool { keyStatus != .off }
  @Published private(set) var login = SMAppService.mainApp.status
  private lazy var audio = AudioEngine { [weak self] snapshot, error in
    guard let self else { return }
    loading = false
    if let snapshot, snapshot != state { state = snapshot }
    if let error { message = error.localizedDescription }
  }
  private let keys: VolumeKeyListener
  private let defaults: UserDefaults
  private var permissionCheck: Task<Void, Never>?
  private var volumePending: Command?
  private var writing = false

  init(keys: VolumeKeyListener = VolumeKeys(), defaults: UserDefaults = .standard) {
    self.keys = keys
    self.defaults = defaults
    keys.pressed = { [weak self] action in
      guard let self, keyStatus == .listening, state.supportsVolumeKeys else { return }
      level(action)
    }
    if defaults.bool(forKey: "volumeKeys") { startKeys() }
    audio.start()
  }

  func refresh() {
    login = SMAppService.mainApp.status
    if keyStatus == .needsPermission || keyStatus == .listening { startKeys() }
    audio.perform(.refresh)
  }

  func edit(_ group: MultiOutput? = nil) {
    message = nil
    editor = EditingSession(GroupDraft(group: group))
  }

  func run(_ command: Command) {
    guard !busy else { return }
    finishDrag()
    busy = true
    message = nil
    audio.perform(command) { [weak self] error in
      guard let self else { return }
      busy = false
      if error == nil || error is SavedButInactive {
        editor = nil
        removing = nil
      }
    }
  }

  func level(_ action: LevelAction, member: String? = nil) {
    guard !busy, let route = state.defaultUID else { return }
    let command = Command.level(route: route, member: member, action: action)
    if case .set = action {
      volumePending = command
      flushSlider()
    } else {
      finishDrag()
      audio.perform(command)
    }
  }

  private func finishDrag() {
    if let volumePending { audio.perform(volumePending) }
    volumePending = nil
  }

  private func flushSlider() {
    guard !writing, let command = volumePending else { return }
    writing = true
    volumePending = nil
    audio.perform(command) { [weak self] _ in
      self?.writing = false
      self?.flushSlider()
    }
  }

  func enableKeys(_ enabled: Bool) {
    // macOS may relaunch the app during approval. Save the choice before requesting access.
    defaults.set(enabled, forKey: "volumeKeys")
    permissionCheck?.cancel()
    guard enabled else {
      keys.stop()
      keyStatus = .off
      return
    }
    if !keys.hasAccess { keys.requestAccess() }
    startKeys()
    if keyStatus == .needsPermission { awaitKeyPermission() }
  }

  // Opening Settings dismisses the panel and stops its refresh loop. Give the user
  // time to approve, then fall back to checking when they next open the panel.
  private func awaitKeyPermission() {
    permissionCheck?.cancel()
    permissionCheck = Task { [weak self] in
      for _ in 0..<60 {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let self, keyStatus == .needsPermission else { return }
        startKeys()
      }
    }
  }

  private func startKeys() {
    guard keys.hasAccess else {
      if keyStatus == .listening { keys.stop() }
      if keyStatus != .needsPermission { keyStatus = .needsPermission }
      return
    }
    guard keyStatus != .listening else { return }
    do {
      try keys.start()
      keyStatus = .listening
    } catch {
      keyStatus = .failed(error.localizedDescription)
    }
  }

  func openInputMonitoring() {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"),
          NSWorkspace.shared.open(url) else {
      message = "Allow RealSound in System Settings → Privacy & Security → Input Monitoring."
      return
    }
    awaitKeyPermission()
  }

  func toggleLogin() {
    do {
      switch login {
      case .enabled: try SMAppService.mainApp.unregister()
      case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
      default: try SMAppService.mainApp.register()
      }
      login = SMAppService.mainApp.status
    } catch { message = error.localizedDescription }
  }

  func openSetup() {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.audio.AudioMIDISetup")
    else {
      message = "Couldn’t find Audio MIDI Setup."
      return
    }
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
      if let error { DispatchQueue.main.async { [weak self] in self?.message = error.localizedDescription } }
    }
  }

  func openBluetooth() {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings"),
          NSWorkspace.shared.open(url) else {
      message = "Connect your speaker in System Settings → Bluetooth."
      return
    }
  }
}
