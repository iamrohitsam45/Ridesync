// swift-tools-version:5.9
// RideSyncKit — platform-independent domain logic for RideSync.
// Pure Swift + Foundation only, so it builds and tests on macOS, iOS and Linux CI.
import PackageDescription

let package = Package(
    name: "RideSyncKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RideSyncKit", targets: ["RideSyncKit"])
    ],
    targets: [
        .target(
            name: "RideSyncKit",
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "RideSyncKitTests",
            dependencies: ["RideSyncKit"]
        )
    ]
)
