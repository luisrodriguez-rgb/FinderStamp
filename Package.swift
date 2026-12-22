// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FinderStamp",
    defaultLocalization: "es",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "FinderStampCore",
            targets: ["FinderStampCore"]
        ),
        .executable(
            name: "FinderStamp",
            targets: ["FinderStampApp"]
        )
    ],
    targets: [
        .target(
            name: "FinderStampCore",
            path: "Sources/FinderStampCore",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("ImageIO"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("WebKit")
            ]
        ),
        .executableTarget(
            name: "FinderStampApp",
            dependencies: ["FinderStampCore"],
            path: "Sources/FinderStampApp",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "FinderStampCoreTests",
            dependencies: ["FinderStampCore"],
            path: "Tests/FinderStampCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "FinderStampAppTests",
            dependencies: ["FinderStampApp", "FinderStampCore"],
            path: "Tests/FinderStampAppTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
