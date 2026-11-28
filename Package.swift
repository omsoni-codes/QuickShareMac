// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuickShareMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "QuickShareCore", targets: ["QuickShareCore"]),
        .executable(name: "QuickShareMac", targets: ["QuickShareMac"])
    ],
    targets: [
        .target(
            name: "QuickShareCore",
            path: "Sources/QuickShareCore"
        ),
        .executableTarget(
            name: "QuickShareMac",
            dependencies: ["QuickShareCore"],
            path: "Sources/QuickShareMac"
        ),
        .testTarget(
            name: "QuickShareCoreTests",
            dependencies: ["QuickShareCore"],
            path: "Tests/QuickShareCoreTests"
        )
    ]
)
