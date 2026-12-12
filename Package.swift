// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Delight",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Delight", targets: ["MailApp"]),
        .executable(name: "delight-mail", targets: ["MailCLI"]),
        .library(name: "MailCore", targets: ["MailCore"]),
    ],
    targets: [
        .target(name: "MailCurl", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "MailCore", dependencies: ["MailCurl"]),
        .executableTarget(name: "MailCLI", dependencies: ["MailCore"]),
        .executableTarget(
            name: "MailApp",
            dependencies: ["MailCore"],
            swiftSettings: [
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .enableUpcomingFeature("InferIsolatedConformances"),
            ]
        ),
        .testTarget(name: "MailCoreTests", dependencies: ["MailCore", "MailCurl"]),
        .testTarget(name: "MailAppTests", dependencies: ["MailApp", "MailCore"]),
    ],
    swiftLanguageModes: [.v6]
)
