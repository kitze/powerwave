// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VoxCore",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "VoxCoreCore", targets: ["VoxCoreCore"]),
        .executable(name: "PowerWave", targets: ["VoxCoreApp"]),
        .executable(name: "powerwave-mcp", targets: ["VoxCoreMCP"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.7.0"),
        .package(url: "https://github.com/kitze/glink-kit-swift", from: "0.4.1")
    ],
    targets: [
        .target(
            name: "CVoxDSP",
            path: "Sources/CVoxDSP",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-O3", "-ffast-math", "-std=c11"])
            ],
            linkerSettings: [
                .linkedFramework("Accelerate")
            ]
        ),
        .target(
            name: "CVST3Host",
            path: "Sources/CVST3Host",
            publicHeadersPath: "include",
            cxxSettings: [
                .unsafeFlags(["-O2", "-std=c++17"])
            ],
            linkerSettings: [
                .linkedFramework("CoreFoundation")
            ]
        ),
        .target(
            name: "VoxCoreCore",
            dependencies: [
                "CVoxDSP",
                "CVST3Host",
                .product(name: "GlinkKit", package: "glink-kit-swift")
            ],
            path: "Sources/VoxCore",
            resources: [
                .copy("Resources/Mics"),
                .copy("Resources/Interfaces")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudioKit"),
                .linkedFramework("Accelerate"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Network"),
                .linkedFramework("QuartzCore")
            ]
        ),
        .executableTarget(
            name: "VoxCoreApp",
            dependencies: [
                "VoxCoreCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/VoxCoreApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .executableTarget(
            name: "VoxCoreMCP",
            dependencies: [],
            path: "Sources/VoxCoreMCP",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "VoxCoreTests",
            dependencies: ["VoxCoreCore", "CVoxDSP"],
            path: "Tests/VoxCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
