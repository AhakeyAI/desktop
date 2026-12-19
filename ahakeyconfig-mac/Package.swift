// swift-tools-version: 5.9

import PackageDescription
let package = Package(
    name: "AhaKeyConfig",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "AhaKeyConfig", targets: ["AhaKeyConfig"]),
        .executable(name: "ahakeyconfig-agent", targets: ["AhaKeyConfigAgent"]),
        .executable(name: "ahakey-release-check", targets: ["AhaKeyReleaseCheck"]),
        .executable(name: "PluginShowcase", targets: ["PluginShowcase"]),
        .library(name: "AhaKeyPluginKit", targets: ["AhaKeyPluginKit"]),
    ],
    dependencies: [
        .package(path: "../vibebar"),
    ],

    targets: [
        .target(
            name: "AhaKeyAudioTapGuard",
            path: "Sources/AhaKeyAudioTapGuard",
            publicHeadersPath: "include"
        ),
        .target(
            name: "AhaKeyPluginKit",
            path: "Sources/AhaKeyPluginKit"
        ),
        .executableTarget(
            name: "Plugin",
            dependencies: ["AhaKeyPluginKit"],
            path: "Sources/AhaKeyPlugin"
        ),
        .executableTarget(
            name: "PluginShowcase",
            dependencies: ["AhaKeyPluginKit"],
            path: "Sources/AhaKeyPluginShowcase"
        ),
        .executableTarget(
            name: "AhaKeyConfig",
            dependencies: [
                "AhaKeyAudioTapGuard",
                "AhaKeyPluginKit",
                "AhaKeyConfigShared",
                .product(name: "VibeBar", package: "VibeBar"),
            ],
            path: "Sources",
            exclude: ["Shared", "Agent", "ReleaseTools", "AhaKeyPlugin", "AhaKeyPluginKit", "AhaKeyPluginShowcase", "AhaKeyAudioTapGuard"],
            // 与 scripts/build.sh 中 Info.plist 一致。嵌入 __info_plist 段后 TCC 可识别。
            // Debug 使用单独 plist：系统在「隐私与安全性」列表中显示为「AhaKey Studio（调试）」，与正式包区分。
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Packaging/AhaKeyConfig-EmbeddedInfo-Debug.plist",
                ], .when(platforms: [.macOS], configuration: .debug)),
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Packaging/AhaKeyConfig-EmbeddedInfo.plist",
                ], .when(platforms: [.macOS], configuration: .release)),
            ]
        ),
        .executableTarget(
            name: "AhaKeyConfigAgent",
            dependencies: ["AhaKeyConfigShared"],
            path: "Sources/Agent"
        ),
        .executableTarget(name: "AhaKeyReleaseCheck", dependencies: ["AhaKeyConfigShared"], path: "Sources/ReleaseTools"),
        .target(name: "AhaKeyConfigShared", path: "Sources/Shared"),
        .testTarget(name: "AhaKeyConfigSharedTests", dependencies: ["AhaKeyConfigShared", "AhaKeyReleaseCheck"], path: "Tests/AhaKeyConfigSharedTests"),
        .testTarget(name: "AhaKeyAgentTests", dependencies: ["AhaKeyConfigAgent", "AhaKeyConfigShared"], path: "Tests/AhaKeyAgentTests"),
        .testTarget(
            name: "AhaKeyConfigTests",
            dependencies: ["AhaKeyConfig"],
            path: "Tests/AhaKeyConfigTests"
        ),
    ]
)
