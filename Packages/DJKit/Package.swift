// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DJKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AudioEngine", targets: ["AudioEngine"]),
        .library(name: "Analysis", targets: ["Analysis"]),
        .library(name: "MusicLibrary", targets: ["MusicLibrary"]),
        .library(name: "Controllers", targets: ["Controllers"]),
        .library(name: "Guests", targets: ["Guests"]),
    ],
    targets: [
        // Realtime C++ core exposed through a C API.
        .target(name: "DJCore"),
        // Swift layer: audio session, AVAudioEngine graph, observable state for the UI.
        .target(name: "AudioEngine", dependencies: ["DJCore", "Analysis"]),
        // Value types for what the analyser finds: tempo, key, waveform.
        .target(name: "Analysis"),
        // Tracks, playlists, search, suggestions and their storage on disk.
        .target(name: "MusicLibrary", dependencies: ["Analysis"]),
        // MIDI controllers: messages, mappings and the CoreMIDI connection.
        .target(name: "Controllers"),
        // What guests can do from their phones: the rules, and the tiny web
        // server protocol that carries it.
        .target(name: "Guests"),
        .testTarget(name: "GuestsTests", dependencies: ["Guests"]),
        .testTarget(name: "ControllersTests", dependencies: ["Controllers"]),
        .testTarget(name: "DJCoreTests", dependencies: ["DJCore"]),
        .testTarget(name: "AudioEngineTests", dependencies: ["AudioEngine"]),
        .testTarget(name: "AnalysisTests", dependencies: ["Analysis"]),
        .testTarget(name: "MusicLibraryTests", dependencies: ["MusicLibrary", "Analysis"]),
    ],
    cxxLanguageStandard: .cxx17
)
