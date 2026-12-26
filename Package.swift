// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "BurnMeter",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BurnMeter", targets: ["BurnMeter"])
    ],
    targets: [
        .executableTarget(
            name: "BurnMeter",
            path: "Sources/BurnMeter"
        ),
        .testTarget(
            name: "BurnMeterTests",
            dependencies: ["BurnMeter"],
            path: "Tests/BurnMeterTests"
        )
    ]
)
