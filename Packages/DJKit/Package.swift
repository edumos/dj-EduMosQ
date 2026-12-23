// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DJKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AudioEngine", targets: ["AudioEngine"]),
        .library(name: "Analysis", targets: ["Analysis"]),
        .library(name: "MusicLibrary", targets: ["MusicLibrary"]),
    ],
    targets: [
        // Realtime C++ core exposed through a C API.
        .target(name: "DJCore"),
        // Swift layer: audio session, AVAudioEngine graph, observable state for the UI.
        .target(name: "AudioEngine", dependencies: ["DJCore", "Analysis"]),
        // Value types for what the analyser finds: tempo, key, waveform.
        .target(name: "Analysis"),
        // Tracks, playlists, cue points (Phase 4).
        .target(name: "MusicLibrary"),
        .testTarget(name: "DJCoreTests", dependencies: ["DJCore"]),
        .testTarget(name: "AnalysisTests", dependencies: ["Analysis"]),
    ],
    cxxLanguageStandard: .cxx17
)
