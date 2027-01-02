// swift-tools-version: 6.0

import PackageDescription

#if os(Linux)
import Foundation
let ios16SwiftUICompatTBD = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Config/iOS16SwiftUICompat.tbd")
    .path
let openJumpAppleLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(
        [
            "-Xlinker", ios16SwiftUICompatTBD,
        ],
        .when(platforms: [.iOS])
    ),
]
#else
let openJumpAppleLinkerSettings: [LinkerSetting] = []
#endif

let package = Package(
    name: "OpenJumpApple",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v16),
    ],
    products: [
        // An xtool project should contain exactly one library product,
        // representing the main app.
        .library(
            name: "OpenJumpApple",
            targets: ["OpenJumpApple"]
        ),
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite3",
            pkgConfig: "sqlite3"
        ),
        .target(
            name: "OpenJumpCore",
            dependencies: [
                .target(name: "CSQLite3", condition: .when(platforms: [.linux])),
            ]
        ),
        .target(
            name: "OpenJumpApple",
            dependencies: ["OpenJumpCore"],
            exclude: [
                "Resources/de.lproj",
                "Resources/en.lproj",
                "Resources/es-419.lproj",
                "Resources/es.lproj",
                "Resources/fr.lproj",
                "Resources/hi.lproj",
                "Resources/it.lproj",
                "Resources/ja.lproj",
                "Resources/ko.lproj",
                "Resources/pl.lproj",
                "Resources/pt-BR.lproj",
                "Resources/pt-PT.lproj",
                "Resources/tr.lproj",
                "Resources/zh-Hans.lproj",
            ],
            resources: [
                .process("Resources"),
            ],
            linkerSettings: openJumpAppleLinkerSettings
        ),
        .testTarget(
            name: "OpenJumpCoreTests",
            dependencies: [
                "OpenJumpCore",
                .target(name: "CSQLite3", condition: .when(platforms: [.linux])),
            ],
            resources: [
                .copy("Fixtures"),
            ]
        ),
        .testTarget(
            name: "OpenJumpAppleTests",
            dependencies: ["OpenJumpApple", "OpenJumpCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
