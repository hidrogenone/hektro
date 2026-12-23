// swift-tools-version:6.2
import PackageDescription

// Unhosted AppModel integration tests: no app launch, user bundle or GUI-test runner.
let package = Package(
    name: "HektroAppChecks",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "Packages/HidroVibeKit"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0"),
    ],
    targets: [
        .target(name: "HektroAppCore", dependencies: [
            .product(name: "HidroVibeKit", package: "HidroVibeKit"),
            .product(name: "Sparkle", package: "Sparkle"),
        ], path: "HidroVibe", exclude: ["App/HidroVibeApp.swift", "Resources"]),
        .testTarget(name: "HektroAppChecks", dependencies: ["HektroAppCore"], path: "Tests/HektroAppChecks"),
    ]
)
