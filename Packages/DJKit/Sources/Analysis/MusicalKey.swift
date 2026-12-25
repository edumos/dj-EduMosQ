import Foundation

/// A major or minor key.
public struct MusicalKey: Codable, Hashable, Sendable {
    /// Pitch class of the tonic: 0 = C, 1 = C♯ … 11 = B.
    public let tonic: Int
    public let isMinor: Bool

    public init(tonic: Int, isMinor: Bool) {
        self.tonic = ((tonic % 12) + 12) % 12
        self.isMinor = isMinor
    }

    /// From the analyser's numbering: 0-11 major, 12-23 minor, anything else unknown.
    public init?(analyserIndex: Int) {
        guard (0..<24).contains(analyserIndex) else { return nil }
        self.init(tonic: analyserIndex % 12, isMinor: analyserIndex >= 12)
    }

    /// The key a number of semitones higher (or lower, if negative).
    public func transposed(by semitones: Int) -> MusicalKey {
        MusicalKey(tonic: tonic + semitones, isMinor: isMinor)
    }

    private static let majorNames = ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    private static let minorNames = ["Cm", "C♯m", "Dm", "E♭m", "Em", "Fm", "F♯m", "Gm", "G♯m", "Am", "B♭m", "Bm"]

    /// Conventional name, e.g. "A♭" or "F♯m".
    public var name: String {
        isMinor ? Self.minorNames[tonic] : Self.majorNames[tonic]
    }

    /// Position on the Camelot wheel, 1…12. A minor key shares its number with its relative major.
    public var camelotNumber: Int {
        let majorTonic = isMinor ? (tonic + 3) % 12 : tonic
        return (majorTonic * 7 + 7) % 12 + 1
    }

    /// Camelot notation, e.g. "8A" for A minor and "8B" for C major.
    public var camelot: String {
        "\(camelotNumber)\(isMinor ? "A" : "B")"
    }

    /// Whether two tracks in these keys mix harmonically: the same key, its
    /// relative major or minor, or a neighbour on the Camelot wheel.
    public func isCompatible(with other: MusicalKey) -> Bool {
        if isMinor != other.isMinor { return camelotNumber == other.camelotNumber }
        let distance = abs(camelotNumber - other.camelotNumber)
        return distance <= 1 || distance == 11
    }
}
