import AppKit

/// A template version of the stereo mark, drawn at menu bar scale for both display densities.
enum BrandMark {
  @MainActor static let image: NSImage = {
    let image = NSImage(size: NSSize(width: 22, height: 16), flipped: false) { _ in
      NSColor.black.setFill()
      for x: CGFloat in [0, 15] {
        let speaker = NSBezierPath(roundedRect: NSRect(x: x, y: 2, width: 7, height: 12),
                                   xRadius: 2, yRadius: 2)
        speaker.windingRule = .evenOdd
        speaker.appendOval(in: NSRect(x: x + 2.5, y: 10, width: 2, height: 2))
        speaker.appendOval(in: NSRect(x: x + 1.5, y: 4, width: 4, height: 4))
        speaker.fill()
      }
      for center: CGFloat in [9, 11, 13] {
        let height: CGFloat = center == 11 ? 8 : 4
        let bar = NSRect(x: center - 0.625, y: 8 - height / 2, width: 1.25, height: height)
        NSBezierPath(roundedRect: bar, xRadius: 0.625, yRadius: 0.625).fill()
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "RealSound"
    return image
  }()
}
