import Analysis
import Foundation

/// Works out how a DJ mixes from the sessions they recorded: how long their
/// blends last, whether they swap the bass and when, and whether they filter
/// the old track out. Automix can then mix the same way.
public enum StyleLearner {
    /// One passage from a track to the next, as it was played.
    public struct Transition: Equatable, Sendable {
        /// How long both tracks were heard together.
        public var seconds: TimeInterval
        /// The same in beats of the outgoing track, when its tempo is known.
        public var beats: Double?
        /// The bass of one of the tracks was cut during the blend.
        public var cutBass: Bool
        /// How far through the blend the outgoing bass went, 0…1.
        public var swapPoint: Double?
        /// The outgoing track was filtered away.
        public var filtered: Bool
    }

    /// Fewer transitions than this say too little about anybody's style.
    public static let fewestTransitions = 3
    /// A deck this quiet does not count as heard.
    static let audibleLevel: Float = 0.12
    /// An EQ or filter knob this far from the centre was moved on purpose.
    static let cutLevel: Float = 0.45
    /// Both tracks together for less than this is a cut, not a blend.
    static let shortestBlend = 2.0
    static let longestBlend = 240.0

    private static func level(_ deck: DeckSnapshot, index: Int, crossfader: Float) -> Float {
        guard deck.isPlaying, deck.trackID != nil else { return 0 }
        // The crossfader takes a side down as it moves to the other.
        let side = index == 0 ? min(1 - crossfader, 1) : min(1 + crossfader, 1)
        return deck.fader * max(side, 0)
    }

    /// The transitions of one session. `bpm` gives the tempo of a track of
    /// the library, if it is known.
    public static func transitions(in session: MixSession, bpm: (UUID) -> Double?) -> [Transition] {
        var decks = session.start.decks
        var crossfader = session.start.crossfader
        guard decks.count == 2 else { return [] }

        var found: [Transition] = []
        var heard = [false, false]
        var heardSince = [0.0, 0.0]
        // While both are heard: when it began, which deck came in, and what was done.
        var blend: (start: TimeInterval, incoming: Int, cutBass: Bool, swapAt: TimeInterval?, filtered: Bool)?

        func observe(at time: TimeInterval) {
            for index in 0..<2 {
                let isHeard = level(decks[index], index: index, crossfader: crossfader) >= audibleLevel
                if isHeard, !heard[index] { heardSince[index] = time }
                if !isHeard, heard[index], let current = blend {
                    // One of the two left: the blend is over.
                    let seconds = time - current.start
                    if index != current.incoming, (shortestBlend...longestBlend).contains(seconds) {
                        let outgoing = decks[index]
                        let tempo = outgoing.trackID.flatMap(bpm).map { $0 * outgoing.tempoRatio }
                        found.append(Transition(
                            seconds: seconds,
                            beats: tempo.map { seconds * $0 / 60 },
                            cutBass: current.cutBass,
                            swapPoint: current.swapAt.map { min(max(($0 - current.start) / seconds, 0), 1) },
                            filtered: current.filtered
                        ))
                    }
                    blend = nil
                }
                heard[index] = isHeard
            }
            if heard[0], heard[1] {
                if blend == nil {
                    // The one heard for less time is the one coming in.
                    let incoming = heardSince[0] > heardSince[1] ? 0 : 1
                    blend = (time, incoming, false, nil, false)
                    // Coming in with the bass already out counts as cutting it.
                    if decks[incoming].eqLow <= -cutLevel { blend?.cutBass = true }
                }
                if let current = blend {
                    let outgoing = decks[1 - current.incoming]
                    if outgoing.eqLow <= -cutLevel {
                        blend?.cutBass = true
                        if current.swapAt == nil { blend?.swapAt = time }
                    }
                    if abs(outgoing.filter) >= cutLevel { blend?.filtered = true }
                }
            }
        }

        observe(at: 0)
        for event in session.events {
            if let index = event.index, decks.indices.contains(index), event.kind != .graphicBand {
                switch event.kind {
                case .load:
                    decks[index].trackID = event.trackID
                    decks[index].isPlaying = false
                case .play: decks[index].isPlaying = true
                case .pause: decks[index].isPlaying = false
                case .fader: decks[index].fader = Float(event.value)
                case .eqLow: decks[index].eqLow = Float(event.value)
                case .filter: decks[index].filter = Float(event.value)
                case .tempoSlider: decks[index].tempoSlider = Float(event.value)
                case .tempoRange: decks[index].tempoRange = Float(event.value)
                default: continue
                }
            } else if event.kind == .crossfader {
                crossfader = Float(event.value)
            } else {
                continue
            }
            observe(at: event.time)
        }
        return found
    }

    /// The DJ's taste as their own sessions show it. Sessions in which
    /// Automix did the mixing are left out: it must not learn from itself.
    /// `nil` when there is too little to go by.
    public static func taste(from sessions: [MixSession], bpm: (UUID) -> Double?) -> MixTaste? {
        let all = sessions.filter { $0.usedAutomix != true }.flatMap { transitions(in: $0, bpm: bpm) }
        guard all.count >= fewestTransitions else { return nil }

        var taste = MixTaste(transitions: all.count)
        let lengths = all.compactMap(\.beats).sorted()
        if lengths.count >= fewestTransitions {
            // Blends are counted in phrases: the nearest whole number of 16 beats.
            let median = lengths[lengths.count / 2]
            let phrases = (median / Double(TrackStructure.blockBeats)).rounded()
            taste.blendBeats = Int(min(max(phrases, 1), 4)) * TrackStructure.blockBeats
        }
        let cuts = all.filter(\.cutBass).count
        taste.swapsBass = cuts * 2 >= all.count
        let points = all.compactMap(\.swapPoint).sorted()
        if points.count >= fewestTransitions {
            taste.swapPoint = min(max(points[points.count / 2], 0.25), 0.75)
        }
        taste.filtersOut = all.filter(\.filtered).count * 2 > all.count
        return taste
    }
}
