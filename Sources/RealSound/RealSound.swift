import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class RealSound: NSObject, NSApplicationDelegate, NSWindowDelegate {
  private let mixer = Mixer()
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var volumeSubscription: AnyCancellable?
  private var panel: OutputPanel?

  static func main() {
    let app = NSApplication.shared
    let delegate = RealSound()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    guard let button = item.button else { return }
    button.image = NSImage(systemSymbolName: "hifispeaker.2.fill", accessibilityDescription: "RealSound")
    button.imagePosition = .imageLeading
    button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    button.toolTip = "RealSound"
    button.target = self
    button.action = #selector(togglePanel)
    volumeSubscription = mixer.$state.map(\.volume).removeDuplicates().sink { [weak button] value in
      button?.title = value.map { " \($0)%" } ?? ""
    }
  }

  @objc private func togglePanel() {
    if let panel {
      panel.close()
      return
    }
    guard let button = item.button, let window = button.window, let screen = window.screen else { return }
    let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
    let panel = OutputPanel(anchor: anchor, visibleFrame: screen.visibleFrame, mixer: mixer)
    self.panel = panel
    panel.delegate = self
    button.highlight(true)
    panel.makeKeyAndOrderFront(nil)
  }

  func windowDidResignKey(_ notification: Notification) {
    guard let panel, notification.object as? NSWindow === panel else { return }
    panel.close()
  }

  func windowWillClose(_ notification: Notification) {
    guard notification.object as? NSWindow === panel else { return }
    item.button?.highlight(false)
    panel = nil
  }

  func applicationDidChangeScreenParameters(_ notification: Notification) {
    panel?.close()
  }
}

/// Grow and shrink downwards from the status item, including when devices disappear.
@MainActor
final class OutputPanel: NSPanel {
  private let anchor: NSRect
  private let visibleFrame: NSRect
  override var canBecomeKey: Bool { true }

  init(anchor: NSRect, visibleFrame: NSRect, mixer: Mixer) {
    self.anchor = anchor
    self.visibleFrame = visibleFrame
    super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
               backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    hidesOnDeactivate = false
    level = .popUpMenu
    collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
    let resize: (NSSize) -> Void = { [weak self] size in
      DispatchQueue.main.async { [weak self] in self?.fit(size) }
    }
    let view = NSHostingView(rootView: Panel(mixer: mixer).background {
      GeometryReader { proxy in
        Color.clear.onChange(of: proxy.size, initial: true) { _, size in resize(size) }
      }
    })
    view.sizingOptions = [.intrinsicContentSize]
    contentView = view
    fit(view.fittingSize)
  }

  func fit(_ size: NSSize) {
    guard size.width > 0, size.height > 0 else { return }
    let width = ceil(size.width)
    let height = ceil(size.height)
    let left = min(max(visibleFrame.minX + 6, floor(anchor.midX - width / 2)),
                   visibleFrame.maxX - width - 6)
    let rect = NSRect(x: left, y: floor(anchor.minY) - height, width: width, height: height)
    guard frame != rect else { return }
    setFrame(rect, display: true, animate: false)
    invalidateShadow()
  }

  override func cancelOperation(_ sender: Any?) { close() }
}
