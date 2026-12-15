// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioStage",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(
            name: "AudioStage",
            targets: ["AudioStage"]
        )
    ],
    targets: [
        .executableTarget(
            name: "AudioStage",
            path: "Sources/AudioStage",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AppKit"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFAudio"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreAudioKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
