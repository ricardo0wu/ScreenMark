// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScreenMark",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ScreenMarkCore", targets: ["ScreenMarkCore"]),
        .executable(name: "ScreenMark", targets: ["ScreenMarkApp"])
    ],
    targets: [
        .target(
            name: "ScreenMarkCore",
            dependencies: [],
            path: "Sources/ScreenMarkCore",
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "ScreenMarkApp",
            dependencies: ["ScreenMarkCore"],
            path: "Sources/ScreenMarkApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Vision")
            ]
        ),
        .testTarget(
            name: "ScreenMarkCoreTests",
            dependencies: ["ScreenMarkCore"],
            path: "Tests/ScreenMarkCoreTests"
        )
    ]
)
