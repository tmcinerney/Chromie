// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Chromie",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", revision: "ee78635d23d52379117554ba72358b65a0612447")
    ],
    targets: [
        .executableTarget(
            name: "Chromie",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/Chromie",
            resources: [.copy("Resources/memory-review.md")]
        )
    ]
)
