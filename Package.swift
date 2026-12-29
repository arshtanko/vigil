// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "Vigil",
  platforms: [.macOS(.v13)],
  targets: [
    .target(name: "VigilCore"),
    .executableTarget(name: "Vigil", dependencies: ["VigilCore"]),
    // XCTest is not part of Command Line Tools, so the checks are a plain program: swift run VigilTests
    .executableTarget(name: "VigilTests", dependencies: ["VigilCore"]),
  ]
)
