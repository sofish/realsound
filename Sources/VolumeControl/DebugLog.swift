import Foundation

/// SwiftUI UI 调试助手
struct DebugLog {
  static func ui(_ message: String) {
    print("🎨 [UI] \(message)")
  }

  static func state(_ message: String) {
    print("📝 [STATE] \(message)")
  }

  static func focus(_ message: String) {
    print("🎯 [FOCUS] \(message)")
  }

  static func audio(_ message: String) {
    print("🔊 [AUDIO] \(message)")
  }

  static func event(_ message: String) {
    print("⚡ [EVENT] \(message)")
  }

  static func error(_ message: String) {
    print("❌ [ERROR] \(message)")
  }
}
