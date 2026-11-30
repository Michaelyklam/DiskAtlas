// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DiskAtlas",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DiskAtlasCore", targets: ["DiskAtlasCore"]),
        .executable(name: "DiskAtlas", targets: ["DiskAtlasApp"]),
        .executable(name: "diskatlas-cli", targets: ["DiskAtlasCLI"]),
    ],
    targets: [
        .target(
            name: "DiskAtlasCore",
            path: "Sources/DiskAtlasCore"
        ),
        .executableTarget(
            name: "DiskAtlasApp",
            dependencies: ["DiskAtlasCore"],
            path: "Sources/DiskAtlasApp"
        ),
        .executableTarget(
            name: "DiskAtlasCLI",
            dependencies: ["DiskAtlasCore"],
            path: "Sources/DiskAtlasCLI"
        ),
        .executableTarget(
            name: "DiskAtlasSelfTest",
            dependencies: ["DiskAtlasCore"],
            path: "Sources/DiskAtlasSelfTest"
        ),
    ]
)
