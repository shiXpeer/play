// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShixpeerPlay",
    platforms: [.macOS(.v14)],
    targets: [
        // SwiftPM does not enable ARC for Objective-C targets by default.
        .target(name: "SafariMediaRemote", cSettings: [.unsafeFlags(["-fobjc-arc"])]),
        .executableTarget(name: "ShixpeerPlay", dependencies: ["SafariMediaRemote"]),
        .testTarget(name: "ShixpeerPlayTests", dependencies: ["ShixpeerPlay"]),
    ],
    // HID, notification and CoreAudio callbacks enter MainActor on the main queue.
    // Apple Events are serialized on a separate queue by convention.
    swiftLanguageModes: [.v5]
)
