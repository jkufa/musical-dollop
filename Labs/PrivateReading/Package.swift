// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let oblivious: [Target.Dependency] = [
    .product(name: "ObliviousX", package: "swift-nio-oblivious-http"),
    .product(name: "ObliviousHTTP", package: "swift-nio-oblivious-http"),
    .product(name: "NIOCore", package: "swift-nio"),
    .product(name: "NIOHTTP1", package: "swift-nio"),
]

let package = Package(
    name: "PrivateReading",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "PrivacyLab", targets: ["PrivacyLab"])
    ],
    dependencies: [
        .package(name: "Delight", path: "../.."),
        .package(url: "https://github.com/apple/swift-nio-oblivious-http.git", exact: "0.9.2"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.106.1"),
    ],
    targets: [
        .target(
            name: "PrivateReading",
            dependencies: oblivious + [.product(name: "MailCore", package: "Delight")],
            swiftSettings: strict
        ),
        .target(
            name: "PrivacyParties",
            dependencies: ["PrivateReading", .product(name: "NIOPosix", package: "swift-nio")] + oblivious,
            swiftSettings: strict
        ),
        .executableTarget(
            name: "PrivacyLab",
            dependencies: [
                "PrivateReading", "PrivacyParties", .product(name: "MailCore", package: "Delight"),
                .product(name: "MailApp", package: "Delight"),
            ],
            swiftSettings: strict + [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "PrivateReadingTests",
            dependencies: ["PrivateReading", .product(name: "MailCore", package: "Delight")] + oblivious,
            swiftSettings: strict
        ),
        .testTarget(
            name: "PrivacyPartiesTests",
            dependencies: ["PrivateReading", "PrivacyParties"] + oblivious,
            swiftSettings: strict
        ),
        .testTarget(
            name: "PrivacyPreviewTests",
            dependencies: [
                "PrivacyLab", "PrivateReading", "PrivacyParties", .product(name: "MailApp", package: "Delight"),
                .product(name: "MailCore", package: "Delight"),
            ],
            swiftSettings: strict
        ),
        .testTarget(
            name: "PrivacyLabTests",
            dependencies: ["PrivacyLab", "PrivateReading", "PrivacyParties"],
            swiftSettings: strict
        ),
    ],
    swiftLanguageModes: [.v6]
)
