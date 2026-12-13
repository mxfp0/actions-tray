// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ActionsTray",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "ActionsTray",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/ActionsTray"
        ),
        .testTarget(name: "ActionsTrayTests", dependencies: ["ActionsTray"])
    ]
)
