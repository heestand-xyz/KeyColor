// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "KeyColor",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .visionOS(.v1),
    ],
    products: [
        .library(
            name: "KeyColor",
            targets: ["KeyColor"]
        ),
    ],
    dependencies: [
        .package(
            url: "https://github.com/heestand-xyz/PixelColor",
            from: "3.3.0"
        ),
        .package(
            url: "https://github.com/heestand-xyz/AsyncGraphics",
            from: "4.0.0"
        ),
        .package(
            url: "https://github.com/heestand-xyz/TextureMap",
            from: "3.0.0"
        ),
    ],
    targets: [
        .target(
            name: "KeyColor",
            dependencies: [
                "AsyncGraphics",
                "TextureMap",
                "PixelColor",
            ],
            resources: [.process("Shaders"), .process("Localizable.xcstrings")]
        ),
        .testTarget(
            name: "KeyColorTests",
            dependencies: ["KeyColor"]
        ),
    ]
)
