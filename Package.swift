// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VoxCore",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "VoxCore", targets: ["VoxCore"])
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
        .executableTarget(
            name: "VoxCore",
            dependencies: ["CVoxDSP", "CVST3Host"],
            path: "Sources/VoxCore",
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
        )
    ]
)
