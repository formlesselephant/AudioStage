// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioStage",
    platforms: [
        .macOS("26.0")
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
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreAudioKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "AudioStageTests",
            dependencies: ["AudioStage"],
            path: "Tests/AudioStageTests"
        )
    ]
)
