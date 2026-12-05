// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Peekboard",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Peekboard",
            path: "Sources/Peekboard"
        )
    ],
    swiftLanguageModes: [.v5]
)
