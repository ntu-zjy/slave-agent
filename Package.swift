// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SlaveAgent",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SlaveAgent", targets: ["SlaveAgent"])
    ],
    targets: [
        .executableTarget(
            name: "SlaveAgent",
            path: "Sources/SlaveAgent",
            exclude: [
                "Resources/AppIcon.iconset"
            ],
            resources: [
                .copy("Resources/AppIcon.icns")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Security"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "SlaveAgentTests",
            dependencies: ["SlaveAgent"],
            path: "Tests/SlaveAgentTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
