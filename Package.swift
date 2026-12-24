// swift-tools-version: 6.0

import Foundation
import PackageDescription

let rimePrefix = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent(".build/universal/runtime")
    .path

let coreLibrary = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent(".build/universal/libdsime.a").path

let package = Package(
    name: "Retongue",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "RetongueCore", targets: ["RetongueCore"]),
        .library(name: "RetongueRime", targets: ["RetongueRime"]),
        .executable(name: "RetongueIME", targets: ["RetongueIME"]),
        .executable(name: "retongue-core-checks", targets: ["RetongueCoreChecks"]),
        .executable(name: "retongue-rime-checks", targets: ["RetongueRimeChecks"]),
        .executable(name: "retongue-translation-checks", targets: ["RetongueTranslationChecks"]),
    ],
    targets: [
        .target(name: "RetongueCore"),
        .target(name: "CDsime", publicHeadersPath: "include", linkerSettings: [
            .unsafeFlags([coreLibrary]),
            .linkedFramework("Security"),
            .linkedFramework("SystemConfiguration"),
            .linkedLibrary("iconv"),
        ]),
        .target(
            name: "RetongueRimeBridge",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-I\(rimePrefix)/include"]),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L\(rimePrefix)/lib",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "\(rimePrefix)/lib",
                ]),
                .linkedLibrary("rime"),
            ]
        ),
        .target(
            name: "RetongueRime",
            dependencies: ["RetongueRimeBridge", "RetongueCore"]
        ),
        .executableTarget(
            name: "RetongueIME",
            dependencies: ["RetongueCore", "RetongueRime", "CDsime"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("InputMethodKit"),
            ]
        ),
        .executableTarget(
            name: "RetongueCoreChecks",
            dependencies: ["RetongueCore"]
        ),
        .executableTarget(
            name: "RetongueRimeChecks",
            dependencies: ["RetongueRime", "RetongueCore"]
        ),
        .executableTarget(
            name: "RetongueTranslationChecks",
            dependencies: ["RetongueCore"],
            linkerSettings: [
                .linkedFramework("Translation"),
            ]
        ),
        .testTarget(
            name: "RetongueIntegrationTests",
            dependencies: ["RetongueIME", "RetongueRime", "RetongueCore", "CDsime"]
        ),
        .testTarget(
            name: "RetongueCoreTests",
            dependencies: ["RetongueCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
