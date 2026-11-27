// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StelvioDiagCore",
    defaultLocalization: "it",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "StelvioDiagCore",
            targets: ["StelvioDiagCore"]
        ),
        .executable(
            name: "stelvio-diag-cli",
            targets: ["StelvioDiagCLI"]
        )
    ],
    targets: [
        .target(
            name: "StelvioDiagCore",
            path: "Sources/StelvioDiagCore",
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "StelvioDiagCLI",
            dependencies: ["StelvioDiagCore"],
            path: "Sources/StelvioDiagCLI"
        ),
        .testTarget(
            name: "StelvioDiagCoreTests",
            dependencies: ["StelvioDiagCore"],
            path: "Tests/StelvioDiagCoreTests"
        )
    ]
)
