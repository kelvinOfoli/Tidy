// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tidy",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: grid layout, tile states, keyboard navigation. No AppKit, fully unit-tested.
        .target(name: "TidyCore"),
        // The menu-bar app: window discovery, thumbnails, Accessibility, overlay UI.
        .executableTarget(
            name: "Tidy",
            dependencies: ["TidyCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "TidyCoreTests", dependencies: ["TidyCore"]),
    ]
)
