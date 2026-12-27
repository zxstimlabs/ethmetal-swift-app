// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "EthmetalKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "EthmetalKit", targets: ["EthmetalKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/attaswift/BigInt", from: "5.7.0"),
        // Keccak-256 only. The app is view-only: nothing here signs.
        .package(url: "https://github.com/krzyzanowskim/CryptoSwift", from: "1.9.0"),
        // ENSIP-15 name normalization, by its author.
        .package(url: "https://github.com/adraffy/ENSNormalize.swift", from: "1.0.1"),
    ],
    targets: [
        .target(
            name: "EthmetalKit",
            dependencies: [
                .product(name: "BigInt", package: "BigInt"),
                .product(name: "CryptoSwift", package: "CryptoSwift"),
                .product(name: "ENSNormalize", package: "ENSNormalize.swift"),
            ],
            resources: [.process("Resources")],
            swiftSettings: settings
        ),
        .testTarget(
            name: "EthmetalKitTests",
            dependencies: ["EthmetalKit"],
            resources: [.copy("Fixtures")],
            swiftSettings: settings
        ),
    ]
)
