import SwiftUI

@main
struct RealSound: App {
  @StateObject private var mixer = Mixer()

  var body: some Scene {
    MenuBarExtra {
      Panel(mixer: mixer)
    } label: {
      HStack(spacing: 3) {
        Image(systemName: "hifispeaker.2.fill")
        if let level = mixer.state.volume {
          Text("\(level)%").monospacedDigit()
        }
      }
      .accessibilityLabel("RealSound")
    }
    .menuBarExtraStyle(.window)
  }
}
