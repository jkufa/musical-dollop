// swift-tools-version: 6.2
import PackageDescription

let appSettings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Delight",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Delight", targets: ["Delight"]),
        .library(name: "MailApp", targets: ["MailApp"]),
        .executable(name: "SwiftUILab", targets: ["SwiftUILab"]),
        .executable(name: "delight-mail", targets: ["MailCLI"]),
        .library(name: "MailCore", targets: ["MailCore"]),
    ],
    targets: [
        .target(name: "MailCurl", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "MailCore", dependencies: ["MailCurl"]),
        .executableTarget(name: "MailCLI", dependencies: ["MailCore"]),
        .executableTarget(name: "Delight", dependencies: ["MailApp"], swiftSettings: appSettings),
        .target(
            name: "MailApp",
            dependencies: ["MailCore"],
            exclude: ["SwiftUILab", "Icons/AppIcon.icon"],
            resources: [.process("Icons")],
            swiftSettings: appSettings
        ),
        .executableTarget(
            name: "SwiftUILab", dependencies: ["MailApp"], path: "Sources/MailApp/SwiftUILab",
            swiftSettings: appSettings),
        .testTarget(name: "SwiftUILabTests", dependencies: ["SwiftUILab"]),
        .testTarget(name: "MailCoreTests", dependencies: ["MailCore", "MailCurl"]),
        .testTarget(name: "MailAppTests", dependencies: ["MailApp", "MailCore"]),
    ],
    swiftLanguageModes: [.v6]
)
