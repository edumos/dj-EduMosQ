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
    /// Stem levels, 0…1. Only used by `stemSwap`.
    public var outgoingMelody: Float = 1
    public var incomingMelody: Float = 1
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
    public static func plan(outgoing: MixSide, incoming: MixSide, fadeSeconds: Double = 8) -> MixPlan {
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
            // Clashing keys: keep the overlap short, unless only one melody
            // sounds at a time anyway.
            if let a = outgoing.key, let b = incoming.key, !a.isCompatible(with: b), !stems {
                beats = shortestBlendBeats
            }
            beats = min(beats, max(from.totalBeats - from.phraseOffset, 1))

            let latest = from.lastPhraseStart(leaving: beats)
            let startBeat = from.outroBeats > 0 ? min(from.outroStartBeat, latest) : latest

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
        var start = max(outgoing.duration - length, 0)
        if let from = outgoing.structure {
            let beats = Int((length / from.beatInterval).rounded(.up))
            start = min(start, from.time(ofBeat: Double(from.lastPhraseStart(leaving: beats))))
        }
        return MixPlan(
            style: .filterFade, startTime: max(start, 0), lengthSeconds: length, lengthBeats: 0,
            incomingStart: chosenStart ?? incoming.structure?.mixInTime ?? 0,
            matchesTempo: false
        )
    }

    /// The position of every control at `progress` (0…1) through a mix.
    public static func controls(style: MixPlan.Style, progress: Double) -> MixControls {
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
            let swap = Float(min(max((p - 0.5) / 0.03, 0), 1))
            var controls = MixControls(crossfade: crossfade)
            controls.incomingLow = swap - 1
            controls.outgoingLow = -swap
            controls.outgoingHigh = Float(-0.5 * max(p - 0.5, 0) / 0.5)
            if style == .stemSwap {
                controls.incomingMelody = swap
                controls.outgoingMelody = 1 - swap
            }
            return controls
        }
    }
}
