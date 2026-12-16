// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CommHarness",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CommHarnessCore", targets: ["CommHarnessCore"]),
        .executable(name: "CommHarnessApp", targets: ["CommHarnessApp"])
    ],
    targets: [
        .target(
            name: "CommHarnessCore",
            path: "Sources/CommHarnessCore"
        ),
        .executableTarget(
            name: "CommHarnessApp",
            dependencies: ["CommHarnessCore"],
            path: "Sources/CommHarnessApp"
        ),
        .testTarget(
            name: "CommHarnessCoreTests",
            dependencies: ["CommHarnessCore"],
            path: "Tests/CommHarnessCoreTests"
        )
    ]
)
