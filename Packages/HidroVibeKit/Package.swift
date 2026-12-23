// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "HidroVibeKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HidroVibeKit", targets: ["HidroVibeKit"]),
        .executable(name: "hv-hook", targets: ["hv-hook"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/migueldeicaza/SwiftTerm",
            revision: "43ba8130f5fb5305c471e252370099e20231ccdf"
        ),
    ],
    targets: [
        .target(
            name: "HidroVibeKit",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")]
        ),
        // Darwin-only on purpose: it runs on every Claude hook and must start fast.
        .executableTarget(name: "hv-hook"),
        .testTarget(
            name: "HidroVibeKitTests",
            dependencies: ["HidroVibeKit", "hv-hook"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
