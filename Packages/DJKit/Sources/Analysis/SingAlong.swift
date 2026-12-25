import Foundation

/// The plan for a sing-along: the music is pulled back for a few beats so
/// the crowd can be heard singing, once or in turns for a duel. Counted in
/// beats, so it lands on the music whatever the tempo.
public struct SingAlong: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The cut of `turn` is coming: get ready.
        case warning(turn: Int, beatsLeft: Double)
        /// The music is pulled back and the crowd sings; `progress` runs 0…1.
        case singing(turn: Int, progress: Double)
        /// The music is back between two turns; `turn` is the one to come.
        case playing(turn: Int)
        case finished
    }

    /// Beat on which the first cut starts.
    public var startBeat: Double
    /// How long each cut lasts.
    public var cutBeats: Double
    /// Music between one turn and the next.
    public var gapBeats: Double
    public var turns: Int

    /// The warning for every turn after the first lasts this long.
    public static let warningBeats = 4.0

    public init(startBeat: Double, cutBeats: Double = 8, gapBeats: Double = 8, turns: Int = 1) {
        self.startBeat = startBeat
        self.cutBeats = max(cutBeats, 1)
        self.gapBeats = max(gapBeats, 0)
        self.turns = max(turns, 1)
    }

    /// The first beat on a grid of `grid` beats that leaves at least `lead`
    /// beats of warning after `beat`. Cuts sound right on a two-bar boundary.
    public static func start(after beat: Double, lead: Double = 4, grid: Double = 8) -> Double {
        guard grid > 0 else { return beat + lead }
        return ((beat + lead) / grid).rounded(.up) * grid
    }

    public func cutStart(turn: Int) -> Double {
        startBeat + Double(turn) * (cutBeats + gapBeats)
    }

    /// Beat on which the music comes back for good.
    public var endBeat: Double { cutStart(turn: turns - 1) + cutBeats }

    public func phase(at beat: Double) -> Phase {
        for turn in 0..<turns {
            let start = cutStart(turn: turn)
            if beat < start {
                // Before the first turn everything is warning; later ones get a short one.
                return turn == 0 || start - beat <= Self.warningBeats
                    ? .warning(turn: turn, beatsLeft: start - beat)
                    : .playing(turn: turn)
            }
            if beat < start + cutBeats {
                return .singing(turn: turn, progress: (beat - start) / cutBeats)
            }
        }
        return .finished
    }

    /// Whether the music should be pulled back at `beat`.
    public func isCut(at beat: Double) -> Bool {
        if case .singing = phase(at: beat) { return true }
        return false
    }
}
