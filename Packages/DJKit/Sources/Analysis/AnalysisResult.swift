import Foundation

/// What the analyser found in one track.
public struct AnalysisResult: Codable, Equatable, Sendable {
    /// Tempo, assuming it is constant. `nil` if none was found.
    public var bpm: Double?
    /// Time of the first beat, in seconds. Beats follow every `60 / bpm` seconds.
    public var firstBeatOffset: TimeInterval
    public var key: MusicalKey?

    public init(bpm: Double?, firstBeatOffset: TimeInterval, key: MusicalKey?) {
        self.bpm = bpm
        self.firstBeatOffset = firstBeatOffset
        self.key = key
    }

    /// Seconds between beats, if a tempo was found.
    public var beatInterval: TimeInterval? {
        guard let bpm, bpm > 0 else { return nil }
        return 60 / bpm
    }
}
