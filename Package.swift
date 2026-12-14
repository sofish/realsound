// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "RealSound",
  platforms: [.macOS(.v14)],
  products: [.executable(name: "RealSound", targets: ["RealSound"])],
  targets: [
    .executableTarget(name: "RealSound"),
    .testTarget(name: "RealSoundTests", dependencies: ["RealSound"])
  ]
)
