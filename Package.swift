// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CruxbeamMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CruxbeamCore", targets: ["CruxbeamCore"]),
        .executable(name: "CruxbeamMac", targets: ["CruxbeamMac"])
    ],
    targets: [
        .target(
            name: "CruxbeamCore",
            path: "Sources/CruxbeamCore"
        ),
        .executableTarget(
            name: "CruxbeamMac",
            dependencies: ["CruxbeamCore"],
            path: "Sources/CruxbeamMac"
        ),
        .testTarget(
            name: "CruxbeamCoreTests",
            dependencies: ["CruxbeamCore"],
            path: "Tests/CruxbeamCoreTests"
        )
    ]
)
