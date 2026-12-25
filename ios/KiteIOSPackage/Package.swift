// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KiteIOSFeature",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v16)],
    products: [
        .library(
            name: "KiteIOSFeature",
            targets: ["KiteIOSFeature"]
        ),
    ],
    dependencies: [
        // Pin the identity: SwiftPM derives a local package's identity from
        // its checkout directory name, which changed from Kite to Pinely
        // when the repository was renamed and broke `package: "Kite"`.
        .package(name: "Pinely", path: "../.."),
    ],
    targets: [
        .target(
            name: "KiteIOSFeature",
            dependencies: [
                .product(name: "KiteCore", package: "Pinely"),
            ],
            path: "Sources/KiteIOSFeature"
        ),
        .testTarget(
            name: "KiteIOSFeatureTests",
            dependencies: [
                "KiteIOSFeature"
            ]
        ),
    ]
)
