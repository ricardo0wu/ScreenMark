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
        .library(name: "ScreenMarkAppKit", targets: ["ScreenMarkAppKit"]),
        .executable(name: "ScreenMark", targets: ["ScreenMarkApp"])
    ],
    targets: [
        .target(
            name: "ScreenMarkCore",
            dependencies: [],
            path: "Sources/ScreenMarkCore",
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("CoreImage")
            ]
        ),
        .target(
            name: "ScreenMarkAppKit",
            dependencies: ["ScreenMarkCore"],
            path: "Sources/ScreenMarkAppKit",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Vision")
            ]
        ),
        .executableTarget(
            name: "ScreenMarkApp",
            dependencies: ["ScreenMarkAppKit"],
            path: "Sources/ScreenMarkApp"
        ),
        .testTarget(
            name: "ScreenMarkCoreTests",
            dependencies: ["ScreenMarkCore"],
            path: "Tests/ScreenMarkCoreTests"
        ),
        .testTarget(
            name: "ScreenMarkAppTests",
            dependencies: ["ScreenMarkCore", "ScreenMarkAppKit"],
            path: "Tests/ScreenMarkAppTests"
        )
    ]
)
