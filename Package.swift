// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "RealSound",
  platforms: [
    .macOS(.v14)
  ],
  products: [
    .executable(name: "RealSound", targets: ["RealSound"])
  ],
  targets: [
    .executableTarget(
      name: "RealSound",
      dependencies: [],
      resources: [
        .process("Assets.xcassets")
      ],
      linkerSettings: [
        .linkedFramework("CoreAudio"),
        .linkedFramework("AudioToolbox"),
        .linkedFramework("AppKit"),
        .linkedFramework("SwiftUI"),
        .linkedFramework("IOKit"),
        .linkedFramework("ServiceManagement")
      ]
    )
  ]
)

