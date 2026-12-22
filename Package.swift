// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Wall-E",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Wall-E", targets: ["WallE"])
    ],
    targets: [
        .executableTarget(
            name: "WallE",
            path: "Sources/WallE"
        )
    ],
    swiftLanguageModes: [.v5]
)
