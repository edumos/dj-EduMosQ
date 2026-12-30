import Foundation

/// Chooses how to mix out of one track into the next, the way a DJ with a
/// repertoire does: the technique that suits the two tracks, and not the
/// same one every time.
public enum MixDirector {
    /// The techniques in the order they are preferred when equally good.
    static let repertoire: [MixPlan.Style] = [
        .stemSwap, .vocalOver, .bassSwap, .filterSweep, .loopBlend, .rollDrop, .echoOut, .filterFade,
    ]

    /// How well each technique that can be used suits the pair. `recent`
    /// holds the techniques of the mixes before this one, the latest last.
    public static func scores(
        outgoing: MixSide, incoming: MixSide, recent: [MixPlan.Style] = []
    ) -> [MixPlan.Style: Double] {
        let blends = TransitionPlanner.canBlend(outgoing, incoming)
        let stems = outgoing.hasStems && incoming.hasStems
        var clashes = false
        if let a = outgoing.key, let b = incoming.key { clashes = !a.isCompatible(with: b) }
        // More than zero when the new track is the more intense of the two.
        var lift = 0.0
        if let from = outgoing.structure, let to = incoming.structure { lift = to.energy - from.energy }

        var scores: [MixPlan.Style: Double] = [:]
        if blends {
            if stems {
                // Layer by layer, two melodies never meet: the best there is.
                scores[.stemSwap] = 3
                // A voice over the other track's music needs keys that agree.
                if !clashes { scores[.vocalOver] = 2.6 }
            } else {
                scores[.bassSwap] = clashes ? 0.8 : 2
            }
            scores[.filterSweep] = clashes ? 0.6 : 1.8
            // A track that ends without winding down has nothing to blend
            // over: a loop of its last bars gives the blend its room.
            let endsFull = (outgoing.structure?.outroBeats ?? 0) < TrackStructure.blockBeats
            scores[.loopBlend] = clashes ? 0.5 : (endsFull ? 2.3 : 1)
        } else {
            scores[.filterFade] = 0.8
        }
        // The cuts need the old track's beats to land on a phrase.
        if outgoing.structure != nil {
            var roll = 1.2
            if lift > 0.05 { roll += 1 }
            if lift < -0.1 { roll -= 1.5 }
            var echo = 1.0
            if lift < -0.05 { echo += 0.5 }
            // Two melodies that fight, or beats that cannot be matched: the
            // less the tracks overlap, the better.
            if clashes {
                roll += 0.8
                echo += 0.8
            }
            if !blends {
                roll += 1
                echo += 1
            }
            scores[.rollDrop] = roll
            scores[.echoOut] = echo
        }

        // What was just heard waits its turn.
        let penalties = [1.5, 0.8, 0.3]
        for (age, style) in recent.reversed().prefix(penalties.count).enumerated() {
            if let score = scores[style] { scores[style] = score - penalties[age] }
        }
        return scores
    }

    /// The technique for this mix.
    public static func choose(outgoing: MixSide, incoming: MixSide, recent: [MixPlan.Style] = []) -> MixPlan.Style {
        let marks = scores(outgoing: outgoing, incoming: incoming, recent: recent)
        var best = MixPlan.Style.filterFade
        var bestScore = -Double.infinity
        for style in repertoire {
            if let score = marks[style], score > bestScore {
                best = style
                bestScore = score
            }
        }
        return best
    }
}
