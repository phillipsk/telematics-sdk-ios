// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TelematicsEngine",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "TelematicsEngine",
            targets: ["TelematicsEngine"]
        )
    ],
    targets: [
        .target(
            name: "TelematicsEngine",
            path: "Sources/TelematicsEngine"
        ),
        .testTarget(
            name: "TelematicsEngineTests",
            dependencies: ["TelematicsEngine"],
            path: "Tests/TelematicsEngineTests"
        )
    ]
)
