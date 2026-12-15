// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MusicAUHost",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(
            name: "MusicAUHost",
            targets: ["MusicAUHost"]
        )
    ],
    targets: [
        .executableTarget(
            name: "MusicAUHost",
            path: "Sources/MusicAUHost",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFAudio"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreAudioKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
