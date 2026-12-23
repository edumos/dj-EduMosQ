import Foundation

/// Result of analysing one track. Produced by the analyser arriving in Phase 2.
public struct AnalysisResult: Codable, Equatable, Sendable {
    public var bpm: Double
    /// Position of the first downbeat, in seconds from the start of the file.
    public var firstBeatOffset: TimeInterval
    /// Musical key in Camelot notation, e.g. "8A".
    public var camelotKey: String?

    public init(bpm: Double, firstBeatOffset: TimeInterval, camelotKey: String? = nil) {
        self.bpm = bpm
        self.firstBeatOffset = firstBeatOffset
        self.camelotKey = camelotKey
    }
}
