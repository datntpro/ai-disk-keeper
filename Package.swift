// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AIDiskKeeper",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AIDiskKeeper", targets: ["AIDiskKeeper"]),
        .library(name: "DiskKeeperCore", targets: ["DiskKeeperCore"]),
        // Machine status for coding agents (`adk status`); shipped at Contents/MacOS/adk. Reads one file, no app launch.
        .executable(name: "adk", targets: ["adk"]),
    ],
    dependencies: [
        // Sparkle 2: signed, user-approved app updates (EdDSA, HTTPS appcast). Linked by the UI target only.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"),
    ],
    targets: [
        // Read-only NVMe SMART page through Apple's public IOKit plug-in (H9). C because the plug-in is a COM vtable.
        .target(name: "CNVMeSMART", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        // Scan engine, scanner rules, safety policy, cleanup engine. No UI code.
        .target(
            name: "DiskKeeperCore",
            dependencies: ["CNVMeSMART"],
            resources: [.copy("Resources/Rules")],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        // SwiftUI views and view models. A library so view models are testable without importing an executable.
        .target(
            name: "AIDiskKeeperUI",
            dependencies: ["DiskKeeperCore", .product(name: "Sparkle", package: "Sparkle")],
            resources: [.process("Resources/Localizable.xcstrings")],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        // SwiftUI app entry (window + menu bar). Thin layer over AIDiskKeeperUI.
        .executableTarget(
            name: "AIDiskKeeper",
            dependencies: ["DiskKeeperCore", "AIDiskKeeperUI"],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .executableTarget(
            name: "adk",
            dependencies: ["DiskKeeperCore"],
            path: "Sources/adk",
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        // Developer-only read-only scan CLI (`swift run adk-scan`). Not a product; never shipped in the app.
        .executableTarget(
            name: "adk-scan",
            dependencies: ["DiskKeeperCore"],
            path: "Sources/adk-scan",
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "DiskKeeperCoreTests",
            dependencies: ["DiskKeeperCore"]
        ),
        .testTarget(
            name: "AIDiskKeeperUITests",
            dependencies: ["AIDiskKeeperUI", "DiskKeeperCore"],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
    ]
)
