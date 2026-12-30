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
        /// Beat-matched blend. The new track comes in muffled and opens up;
        /// after the bass lines swap, the old one thins out until it is gone.
        case filterSweep
        /// The old track is thrown into an echo and cut on the phrase, where
        /// the new one comes in at full; the echoes die away over it.
        case echoOut
        /// The old track's last beats repeat faster and faster while a filter
        /// climbs, and the new one lands on its first full-energy part.
        case rollDrop

        /// Beat-matched blend over a loop: the old track repeats its last
        /// full-energy bars for as long as the blend needs, so a track with
        /// no outro can still be mixed out of at length.
        case loopBlend
        /// The voice of the old track over the music of the new one, then
        /// the new track's own voice. Needs stems on both.
        case vocalOver

        /// Whether both tracks sound together for a while, beat on beat.
        public var isBlend: Bool {
            switch self {
            case .stemSwap, .bassSwap, .filterSweep, .loopBlend, .vocalOver: true
            case .filterFade, .echoOut, .rollDrop: false
            }
        }
    }

    /// Beats a cut takes: the build before it, or the echo around it.
    public static let cutBeats = 8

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
    /// Beats of the outgoing track, from `startTime`, that repeat for the
    /// whole mix; zero when it plays on as usual.
    public var loopBeats = 0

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
    public var outgoingMid: Float = 0
    /// 0 = off … 1 = high-pass fully up.
    public var outgoingFilter: Float = 0
    /// 0 = off … -1 = low-pass fully down.
    public var incomingFilter: Float = 0
    /// How much echo the outgoing track gets, 0…1; `nil` leaves its effect alone.
    public var outgoingEcho: Float?
    /// Repeats this many beats of the outgoing track over and over; `nil` for none.
    public var outgoingRoll: Double?
    /// Stem levels, 0…1. Only used by `stemSwap`, which changes the tracks
    /// over layer by layer: the drums of both run together while the bass,
    /// the voice and the rest of the music change hands one after another.
    public var outgoingDrums: Float = 1
    public var outgoingBass: Float = 1
    public var outgoingVocals: Float = 1
    public var outgoingOther: Float = 1
    public var incomingBass: Float = 1
    public var incomingVocals: Float = 1
    public var incomingOther: Float = 1
}

/// A sound played over a mix to dress it: a rise into a change, a boom on it.
public struct MixSound: Equatable, Sendable {
    public enum Kind: Int, Sendable {
        /// Climbs to its end.
        case riser
        /// A low boom that dies away.
        case impact
        /// Falls away from its start.
        case downlifter
        /// A hiss that grows to its end.
        case swell
    }

    public var kind: Kind
    /// How far through the mix it starts, 0…1.
    public var start: Double
    /// How long it lasts, in the outgoing track's time.
    public var seconds: TimeInterval

    public init(kind: Kind, start: Double, seconds: TimeInterval) {
        self.kind = kind
        self.start = start
        self.seconds = seconds
    }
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
        leaveBy: TimeInterval? = nil, longestBeats: Int = longestBlendBeats, style wanted: MixPlan.Style? = nil
    ) -> MixPlan {
        let chosenStart = incoming.cuePoint.flatMap { $0 > 0 ? $0 : nil }
        if let wanted, wanted == .echoOut || wanted == .rollDrop,
           let planned = cut(wanted, outgoing: outgoing, incoming: incoming, leaveBy: leaveBy) {
            return planned
        }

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
            var clashes = false
            if let a = outgoing.key, let b = incoming.key { clashes = !a.isCompatible(with: b) }
            let loops = wanted == .loopBlend
            let sings = wanted == .vocalOver && stems && !clashes
            if loops {
                // The loop holds the old track, so its outro sets no limit.
                beats = max(min(intro, longestBlendBeats) / TrackStructure.blockBeats * TrackStructure.blockBeats, shortestBlendBeats)
            } else if sings {
                beats = 2 * TrackStructure.blockBeats
            }
            // Clashing keys: keep the overlap short, unless only one melody
            // sounds at a time anyway.
            if clashes, !stems || wanted == .filterSweep || loops {
                beats = shortestBlendBeats
            }
            beats = min(beats, max(longestBeats / TrackStructure.blockBeats * TrackStructure.blockBeats, shortestBlendBeats))
            if !loops { beats = min(beats, max(from.totalBeats - from.phraseOffset, 1)) }

            let latest = from.lastPhraseStart(leaving: loops ? TrackStructure.blockBeats : beats)
            var startBeat = from.outroBeats > 0 ? min(from.outroStartBeat, latest) : latest
            if loops || sings, leaveBy == nil {
                // Over the last full-energy phrases, not over the wind-down.
                startBeat = max(startBeat - (loops ? TrackStructure.blockBeats : beats), from.phraseOffset)
            }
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

            var style: MixPlan.Style = stems ? .stemSwap : .bassSwap
            if let wanted, wanted == .filterSweep || wanted == .bassSwap || loops { style = wanted }
            if sings { style = .vocalOver }
            var plan = MixPlan(
                style: style,
                startTime: from.time(ofBeat: Double(startBeat)),
                lengthSeconds: Double(beats) * from.beatInterval,
                lengthBeats: beats,
                incomingStart: incomingStart,
                matchesTempo: true
            )
            if loops { plan.loopBeats = MixPlan.cutBeats }
            return plan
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

    /// Whether the two tracks can play beat on beat.
    public static func canBlend(_ outgoing: MixSide, _ incoming: MixSide) -> Bool {
        guard outgoing.structure != nil, incoming.structure != nil,
              let change = tempoChange(from: outgoing.bpm, to: incoming.bpm)
        else { return false }
        return abs(change) <= largestTempoChange
    }

    /// A mix in which the new track takes over at once, on a phrase of the
    /// old one. `nil` if the old track has no beat grid to cut on.
    private static func cut(
        _ style: MixPlan.Style, outgoing: MixSide, incoming: MixSide, leaveBy: TimeInterval?
    ) -> MixPlan? {
        guard let from = outgoing.structure else { return nil }
        let beats = MixPlan.cutBeats
        // The phrase the new track comes in on: where the old one starts to
        // wind down, or its last whole phrase.
        let latest = from.lastPhraseStart(leaving: TrackStructure.blockBeats)
        var cutBeat = from.outroBeats > 0 ? min(from.outroStartBeat, latest) : latest
        if let leaveBy {
            let endBeat = Int(((leaveBy - from.firstBeat) / from.beatInterval).rounded(.down))
            let room = endBeat - beats - from.phraseOffset
            cutBeat = min(cutBeat, from.phraseOffset + max(room, 0) / TrackStructure.blockBeats * TrackStructure.blockBeats)
        }
        // The echo starts half the beats before the cut and rings as long
        // after it; the roll ends on the cut.
        let before = style == .echoOut ? beats / 2 : beats
        guard cutBeat >= before else { return nil }
        let startBeat = cutBeat - before

        // The new track plays unheard until the cut, so it is already in
        // step when it is let in. It lands on its first full-energy part.
        let matches = canBlend(outgoing, incoming)
        let speed = matches ? 1 + (tempoChange(from: outgoing.bpm, to: incoming.bpm) ?? 0) : 1
        let lead = Double(before) * from.beatInterval * speed
        var entry = incoming.cuePoint.flatMap { $0 > 0 ? $0 : nil }
        if entry == nil, let to = incoming.structure {
            let skipped = to.introBeats > 0 ? to.introBeats : TrackStructure.blockBeats
            entry = to.time(ofBeat: Double(to.phraseOffset + skipped))
        }
        return MixPlan(
            style: style,
            startTime: from.time(ofBeat: Double(startBeat)),
            lengthSeconds: Double(beats) * from.beatInterval,
            lengthBeats: beats,
            incomingStart: max((entry ?? lead) - lead, 0),
            matchesTempo: matches
        )
    }

    /// The sounds that dress the mix, in the order they start.
    public static func sounds(for plan: MixPlan) -> [MixSound] {
        guard plan.lengthBeats > 0, plan.lengthSeconds > 0 else { return [] }
        let beat = plan.lengthSeconds / Double(plan.lengthBeats)
        /// A sound of `beats` beats that ends `end` of the way through.
        func leading(_ kind: MixSound.Kind, beats: Int, to end: Double) -> MixSound {
            let length = min(Double(beats), end * Double(plan.lengthBeats))
            return MixSound(kind: kind, start: end - length / Double(plan.lengthBeats), seconds: length * beat)
        }
        switch plan.style {
        case .rollDrop:
            // A rise through the roll and a boom where the new track lands.
            return [leading(.riser, beats: plan.lengthBeats, to: 1), MixSound(kind: .impact, start: 1, seconds: 4 * beat)]
        case .echoOut:
            // Something falling away with the echoes.
            return [MixSound(kind: .downlifter, start: 0.5, seconds: plan.lengthSeconds / 2)]
        case .filterSweep:
            return [leading(.swell, beats: 4, to: 0.5)]
        case .loopBlend:
            // The loop builds up to the moment the bass changes hands.
            return [leading(.riser, beats: 8, to: 0.5)]
        case .stemSwap, .bassSwap, .vocalOver, .filterFade:
            return []
        }
    }

    private static func ramp(_ p: Double, from start: Double, to end: Double) -> Float {
        Float(min(max((p - start) / (end - start), 0), 1))
    }

    /// The position of every control at `progress` (0…1) through a mix.
    public static func controls(style: MixPlan.Style, progress: Double, taste: MixTaste? = nil) -> MixControls {
        let p = min(max(progress, 0), 1)
        switch style {
        case .filterFade:
            var controls = MixControls(crossfade: p)
            controls.outgoingFilter = Float(0.75 * p)
            return controls

        case .echoOut:
            // The cut is half way: before it only the old track is heard,
            // with more and more echo on its last beats.
            guard p >= 0.5 else {
                var controls = MixControls(crossfade: 0)
                if p >= 0.25 { controls.outgoingEcho = Float(0.4 + 0.3 * (p - 0.25) / 0.25) }
                return controls
            }
            // After it the old track is silenced before its echo, so only
            // the echoes are left, fading under the new track.
            var controls = MixControls(crossfade: 0.75 + 0.25 * (p - 0.5) / 0.5)
            controls.outgoingEcho = 0.7
            controls.outgoingLow = -1
            controls.outgoingMid = -1
            controls.outgoingHigh = -1
            return controls

        case .rollDrop:
            // Only the old track is heard until the very end.
            var controls = MixControls(crossfade: p >= 0.999 ? 1 : 0)
            controls.outgoingFilter = Float(p < 0.5 ? 0.3 * p / 0.5 : 0.3 + 0.55 * (p - 0.5) / 0.5)
            if p >= 0.999 {
                controls.outgoingRoll = nil
            } else if p >= 0.875 {
                controls.outgoingRoll = 0.125
            } else if p >= 0.75 {
                controls.outgoingRoll = 0.25
            } else if p >= 0.5 {
                controls.outgoingRoll = 0.5
            }
            return controls

        case .filterSweep:
            let crossfade = p < 0.35 ? 0.5 * p / 0.35 : (p < 0.65 ? 0.5 : 0.5 + 0.5 * (p - 0.65) / 0.35)
            let swap = Float(min(max((p - 0.5) / 0.03, 0), 1))
            var controls = MixControls(crossfade: crossfade)
            controls.incomingLow = swap - 1
            controls.outgoingLow = -swap
            // The new track opens up during the first half; the old one
            // thins out during the second.
            controls.incomingFilter = Float(-0.6 * (1 - min(p / 0.5, 1)))
            controls.outgoingFilter = Float(0.8 * min(max((p - 0.5) / 0.5, 0), 1))
            return controls

        case .loopBlend:
            // A bass swap in which the loop thins out once the new track has
            // the bass.
            var blend = Self.controls(style: .bassSwap, progress: p)
            blend.outgoingFilter = 0.6 * ramp(p, from: 0.5, to: 1)
            return blend

        case .vocalOver:
            // The new track is up after a quarter and the old one stays under
            // it, as a voice only, until the last fifth.
            let crossfade = p < 0.25 ? 0.5 * p / 0.25 : (p < 0.8 ? 0.5 : 0.5 + 0.5 * (p - 0.8) / 0.2)
            var controls = MixControls(crossfade: crossfade)
            let swap = ramp(p, from: 0.2, to: 0.23)
            controls.incomingBass = swap
            controls.outgoingBass = 1 - swap
            controls.outgoingOther = 1 - ramp(p, from: 0.15, to: 0.35)
            controls.outgoingDrums = 1 - ramp(p, from: 0.25, to: 0.4)
            // One singer stops before the other starts.
            controls.outgoingVocals = 1 - ramp(p, from: 0.8, to: 0.9)
            controls.incomingVocals = ramp(p, from: 0.9, to: 0.98)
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
