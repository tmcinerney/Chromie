// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Chromie",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Chromie",
            path: "Sources/Chromie"
        )
    ]
)
