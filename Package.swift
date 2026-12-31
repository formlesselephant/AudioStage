// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioStage",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .executable(
            name: "AudioStage",
            targets: ["AudioStage"]
        )
    ],
    targets: [
        .target(name: "MovableDSP", linkerSettings: [.linkedFramework("Accelerate")]),
        .target(name: "UpmixDSP", cxxSettings: [.headerSearchPath(".")]),
        .executableTarget(
            name: "AudioStage",
            dependencies: ["UpmixDSP", "MovableDSP"],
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
            dependencies: ["AudioStage", "UpmixDSP", "MovableDSP"],
            path: "Tests/AudioStageTests",
            exclude: ["UpmixReference.f32"]
        )
    ],
    cxxLanguageStandard: .cxx17
)
