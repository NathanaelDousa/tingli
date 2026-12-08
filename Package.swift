// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Tingli",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Tingli",
            path: "Sources/Tingli",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
