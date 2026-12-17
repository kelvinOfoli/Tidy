// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StayPut",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: grid layout, tile states, keyboard navigation. No AppKit, fully unit-tested.
        .target(name: "StayPutCore"),
        // The menu-bar app: window discovery, thumbnails, Accessibility, overlay UI.
        .executableTarget(
            name: "StayPut",
            dependencies: ["StayPutCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "StayPutCoreTests", dependencies: ["StayPutCore"]),
    ]
)
