// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "DiskLens",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "DiskLens", targets: ["DiskLens"]),
        .library(name: "DiskLensKit", targets: ["DiskLensKit"])
    ],
    targets: [
        .target(
            name: "CDiskScanner",
            path: "Sources/CDiskScanner",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("pthread")
            ]
        ),
        .target(
            name: "DiskLensKit",
            dependencies: ["CDiskScanner"],
            path: "Sources/DiskLensKit"
        ),
        .executableTarget(
            name: "DiskLens",
            dependencies: ["DiskLensKit"],
            path: "Sources/DiskLens"
        ),
        .testTarget(
            name: "DiskLensKitTests",
            dependencies: ["DiskLensKit"],
            path: "Tests/DiskLensKitTests"
        )
    ]
)
