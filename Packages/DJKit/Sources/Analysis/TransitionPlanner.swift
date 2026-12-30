import Foundation

/// What the planner needs to know about one of the two tracks.
public struct MixSide: Equatable, Sendable {
    public var duration: TimeInterval
    public var bpm: Double?
    public var key: MusicalKey?
    public var structure: TrackStructure?
    /// Drums and melody can be turned down separately.
    public var hasStems: Bool
    /// A start point the user chose for the track, if any.
    public var cuePoint: TimeInterval?

    public init(
        duration: TimeInterval, bpm: Double?, key: MusicalKey?, structure: TrackStructure?,
        hasStems: Bool = false, cuePoint: TimeInterval? = nil
    ) {
        self.duration = duration
        self.bpm = bpm
        self.key = key
        self.structure = structure
        self.hasStems = hasStems
        self.cuePoint = cuePoint
    }
}

/// How to get from one track to the next.
public struct MixPlan: Equatable, Sendable {
    public enum Style: String, Sendable {
        /// Beat-matched blend. The new track comes in with drums only; half
        /// way through, the melodies swap, so two melodies or two voices are
        /// never heard together.
        case stemSwap
        /// Beat-matched blend. The new track comes in without bass; half way
        /// through, the bass lines swap.
        case bassSwap
        /// Short fade for tracks that cannot be beat-matched: the old one is
        /// filtered away while the new one comes up.
        case filterFade
    }

    public var style: Style
    /// Where the mix starts, in the outgoing track's time.
    public var startTime: TimeInterval
    /// How long it lasts, in the outgoing track's time.
    public var lengthSeconds: TimeInterval
    /// Its length in beats of the outgoing track; zero for a fade.
    public var lengthBeats: Int
    /// Where the incoming track starts playing, in its own time.
    public var incomingStart: TimeInterval
    /// Match the incoming track's tempo and beats to the outgoing one.
    public var matchesTempo: Bool

    public init(
        style: Style, startTime: TimeInterval, lengthSeconds: TimeInterval, lengthBeats: Int,
        incomingStart: TimeInterval, matchesTempo: Bool
    ) {
        self.style = style
        self.startTime = startTime
        self.lengthSeconds = lengthSeconds
        self.lengthBeats = lengthBeats
        self.incomingStart = incomingStart
        self.matchesTempo = matchesTempo
    }
}

/// Where every control involved in a mix should be at one moment of it.
public struct MixControls: Equatable, Sendable {
    /// 0 = outgoing track only … 1 = incoming track only.
    public var crossfade: Double
    /// EQ knobs: 0 = flat, -1 = fully cut.
    public var outgoingLow: Float = 0
    public var outgoingHigh: Float = 0
    public var incomingLow: Float = 0
    /// 0 = off … 1 = high-pass fully up.
    public var outgoingFilter: Float = 0
    /// Stem levels, 0…1. Only used by `stemSwap`, which changes the tracks
    /// over layer by layer: the drums of both run together while the bass,
    /// the voice and the rest of the music change hands one after another.
    public var outgoingBass: Float = 1
    public var outgoingVocals: Float = 1
    public var outgoingOther: Float = 1
    public var incomingBass: Float = 1
    public var incomingVocals: Float = 1
    public var incomingOther: Float = 1
}

/// How one particular DJ likes to mix, worked out from their recorded
/// sessions. The planner follows it where the tracks allow.
public struct MixTaste: Equatable, Sendable {
    /// Usual length of a beat-matched blend, in beats; `nil` lets the tracks decide.
    public var blendBeats: Int?
    /// Takes the bass out of one track while the other has it.
    public var swapsBass: Bool
    /// How far through the blend the bass changes hands, 0…1.
    public var swapPoint: Double
    /// Filters the old track away as it leaves.
    public var filtersOut: Bool
    /// How many transitions this was learned from.
    public var transitions: Int

    public init(
        blendBeats: Int? = nil, swapsBass: Bool = true, swapPoint: Double = 0.5, filtersOut: Bool = false,
        transitions: Int = 0
    ) {
        self.blendBeats = blendBeats
        self.swapsBass = swapsBass
        self.swapPoint = swapPoint
        self.filtersOut = filtersOut
        self.transitions = transitions
    }
}

public enum TransitionPlanner {
    /// Largest tempo change, as a fraction, that still sounds natural. Beyond
    /// it the tracks are not beat-matched.
    public static let largestTempoChange = 0.08
    public static let shortestBlendBeats = 16
    public static let longestBlendBeats = 64

    /// How far `to` is from `from` in tempo, as a fraction, once tempos an
    /// octave apart are folded together. `nil` if either is unknown.
    public static func tempoChange(from: Double?, to: Double?) -> Double? {
        guard let from, let to, from > 0, to > 0 else { return nil }
        var ratio = from / to
        while ratio > 1.42 { ratio /= 2 }
        while ratio < 0.71 { ratio *= 2 }
        return ratio - 1
    }

    /// Plans the mix out of `outgoing` into `incoming`. `fadeSeconds` is the
    /// length of the fade used when the tracks cannot be blended on the beat.
    /// `leaveBy`: the time in the outgoing track by which it must be gone,
    /// when it is not to play to its end. `longestBeats`: the longest blend.
    public static func plan(
        outgoing: MixSide, incoming: MixSide, fadeSeconds: Double = 8, taste: MixTaste? = nil,
        leaveBy: TimeInterval? = nil, longestBeats: Int = longestBlendBeats
    ) -> MixPlan {
        let chosenStart = incoming.cuePoint.flatMap { $0 > 0 ? $0 : nil }

        if let from = outgoing.structure, let to = incoming.structure,
           let change = tempoChange(from: outgoing.bpm, to: incoming.bpm),
           abs(change) <= largestTempoChange {
            let stems = outgoing.hasStems && incoming.hasStems
            // As long as the shorter of the outro and the intro, so the new
            // track reaches full energy just as the old one leaves.
            let outro = from.outroBeats > 0 ? from.outroBeats : 32
            let intro = to.introBeats > 0 ? to.introBeats : 32
            var beats = min(outro, intro, longestBlendBeats)
            beats = max(beats / TrackStructure.blockBeats * TrackStructure.blockBeats, shortestBlendBeats)
            // The DJ's own usual length, if known, rather than the tracks'.
            if let usual = taste?.blendBeats {
                let whole = usual / TrackStructure.blockBeats * TrackStructure.blockBeats
                beats = min(max(whole, shortestBlendBeats), longestBlendBeats)
            }
            // Clashing keys: keep the overlap short, unless only one melody
            // sounds at a time anyway.
            if let a = outgoing.key, let b = incoming.key, !a.isCompatible(with: b), !stems {
                beats = shortestBlendBeats
            }
            beats = min(beats, max(longestBeats / TrackStructure.blockBeats * TrackStructure.blockBeats, shortestBlendBeats))
            beats = min(beats, max(from.totalBeats - from.phraseOffset, 1))

            let latest = from.lastPhraseStart(leaving: beats)
            var startBeat = from.outroBeats > 0 ? min(from.outroStartBeat, latest) : latest
            if let leaveBy {
                // The last phrase that still leaves room for the blend.
                let endBeat = Int(((leaveBy - from.firstBeat) / from.beatInterval).rounded(.down))
                let room = endBeat - beats - from.phraseOffset
                let limited = from.phraseOffset + max(room, 0) / TrackStructure.blockBeats * TrackStructure.blockBeats
                startBeat = min(startBeat, limited)
            }

            // Start the new track late enough in its intro for the intro to
            // end with the mix.
            let skipped = max(to.introBeats - beats, 0)
            let incomingStart = chosenStart ?? to.time(ofBeat: Double(to.phraseOffset + skipped))

            return MixPlan(
                style: stems ? .stemSwap : .bassSwap,
                startTime: from.time(ofBeat: Double(startBeat)),
                lengthSeconds: Double(beats) * from.beatInterval,
                lengthBeats: beats,
                incomingStart: incomingStart,
                matchesTempo: true
            )
        }

        // No common beat to mix on: a short fade, started on a phrase if the
        // outgoing track has a grid.
        let length = min(max(fadeSeconds, 1), max(outgoing.duration, 1))
        var start = max(min(outgoing.duration, leaveBy ?? outgoing.duration) - length, 0)
        if let from = outgoing.structure {
            let beats = Int((length / from.beatInterval).rounded(.up))
            if leaveBy == nil {
                start = min(start, from.time(ofBeat: Double(from.lastPhraseStart(leaving: beats))))
            }
        }
        return MixPlan(
            style: .filterFade, startTime: max(start, 0), lengthSeconds: length, lengthBeats: 0,
            incomingStart: chosenStart ?? incoming.structure?.mixInTime ?? 0,
            matchesTempo: false
        )
    }

    /// The position of every control at `progress` (0…1) through a mix.
    public static func controls(style: MixPlan.Style, progress: Double, taste: MixTaste? = nil) -> MixControls {
        let p = min(max(progress, 0), 1)
        switch style {
        case .filterFade:
            var controls = MixControls(crossfade: p)
            controls.outgoingFilter = Float(0.75 * p)
            return controls

        case .bassSwap, .stemSwap:
            // Both tracks are fully up through the middle of the blend.
            let crossfade: Double
            if p < 0.35 {
                crossfade = 0.5 * p / 0.35
            } else if p < 0.65 {
                crossfade = 0.5
            } else {
                crossfade = 0.5 + 0.5 * (p - 0.65) / 0.35
            }
            // The swap happens at the half-way phrase, over a moment rather
            // than instantly so it does not click.
            let swapPoint = min(max(taste?.swapPoint ?? 0.5, 0.25), 0.75)
            let swap = Float(min(max((p - swapPoint) / 0.03, 0), 1))
            var controls = MixControls(crossfade: crossfade)
            // A DJ who never touches the bass gets a plain blend, except with
            // stems, where the swap is what keeps two melodies apart.
            if taste?.swapsBass ?? true || style == .stemSwap {
                controls.incomingLow = swap - 1
                controls.outgoingLow = -swap
            }
            if taste?.filtersOut == true {
                controls.outgoingFilter = Float(0.7 * min(max((p - 0.6) / 0.4, 0), 1))
            }
            controls.outgoingHigh = Float(-0.5 * max(p - 0.5, 0) / 0.5)
            if style == .stemSwap {
                func ramp(from start: Double, to end: Double) -> Float {
                    Float(min(max((p - start) / (end - start), 0), 1))
                }
                // Two bass lines muddy the mix: they change hands at once.
                controls.incomingBass = swap
                controls.outgoingBass = 1 - swap
                // Two singers at a time is a quarrel: one stops before the
                // other starts.
                controls.outgoingVocals = 1 - ramp(from: swapPoint - 0.08, to: swapPoint - 0.02)
                controls.incomingVocals = ramp(from: swapPoint + 0.02, to: swapPoint + 0.08)
                // The rest of the music crosses slowly around the swap.
                controls.incomingOther = ramp(from: swapPoint - 0.3, to: swapPoint + 0.1)
                controls.outgoingOther = 1 - ramp(from: swapPoint - 0.1, to: swapPoint + 0.3)
            }
            return controls
        }
    }
}
