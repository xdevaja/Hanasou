// swift-tools-version: 6.2
import PackageDescription

let librarySettings: [SwiftSetting] = [
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]
let package = Package(
  name: "Hanasou",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "ArgmaxCore", path: "Vendor/WhisperKit/Sources/ArgmaxCore", swiftSettings: librarySettings),
    .target(name: "WhisperKit", dependencies: ["ArgmaxCore"],
            path: "Vendor/WhisperKit/Sources/WhisperKit", swiftSettings: librarySettings),
    .executableTarget(name: "Hanasou", dependencies: ["WhisperKit"],
                      swiftSettings: [.swiftLanguageMode(.v5)]),
  ]
)
