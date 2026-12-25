import Foundation

/// Everything about one deck that a recorded session reproduces.
public struct DeckSnapshot: Codable, Equatable, Sendable {
    public var trackID: UUID?
    public var isPlaying = false
    public var position: TimeInterval = 0
    public var tempoSlider: Float = 0
    public var tempoRange: Float = 0.08
    public var keyLock = false
    public var trim: Float = 0
    public var eqLow: Float = 0
    public var eqMid: Float = 0
    public var eqHigh: Float = 0
    public var filter: Float = 0
    public var fader: Float = 1
    public var loopStart: TimeInterval?
    public var loopEnd: TimeInterval?
    public var effect = 1
    public var effectEnabled = false
    public var effectAmount: Float = 0.5
    public var effectBeats: Double = 1
    public var drums: Float = 1
    public var melody: Float = 1

    public init() {}

    /// Playback speed: 1 = as recorded.
    public var tempoRatio: Double { 1 + Double(tempoSlider) * Double(tempoRange) }
    var hasLoop: Bool { loopStart != nil && loopEnd != nil }
}

/// The state of the whole mixer at one instant.
public struct MixSnapshot: Codable, Equatable, Sendable {
    public var decks: [DeckSnapshot]
    public var crossfader: Float = 0
    public var master: Float = 1
    public var graphicEQ: [Float] = []
    public var graphicEQEnabled = true

    public init(decks: [DeckSnapshot]) {
        self.decks = decks
    }
}

/// One thing the DJ did.
public struct SessionEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case load, play, pause, seek
        case tempoSlider, tempoRange, keyLock
        case trim, eqLow, eqMid, eqHigh, filter, fader
        case loop, loopOff
        case effect, effectEnabled, effectAmount, effectBeats
        case drums, melody
        case crossfader, master, graphicBand, graphicEnabled
    }

    /// Seconds since the session started.
    public var time: TimeInterval
    public var kind: Kind
    /// Deck index, or the band for `graphicBand`. Nil for mixer-wide events.
    public var index: Int?
    public var value: Double
    /// Loop end, for `loop`.
    public var value2: Double?
    public var trackID: UUID?
    /// Every deck's playhead when it happened, to line decks up on replay.
    public var positions: [TimeInterval]

    public init(
        time: TimeInterval, kind: Kind, index: Int? = nil, value: Double = 0, value2: Double? = nil,
        trackID: UUID? = nil, positions: [TimeInterval] = []
    ) {
        self.time = time
        self.kind = kind
        self.index = index
        self.value = value
        self.value2 = value2
        self.trackID = trackID
        self.positions = positions
    }
}

/// A recorded mix: where everything was when it started and each move after.
public struct MixSession: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    public var duration: TimeInterval
    public var start: MixSnapshot
    public var events: [SessionEvent]
    /// The audio recorded alongside, if any, in the recordings folder.
    public var audioFileName: String?
    /// Automix made some of the moves. `nil` in sessions saved before this was noted.
    public var usedAutomix: Bool?

    public init(id: UUID = UUID(), date: Date, start: MixSnapshot) {
        self.id = id
        self.date = date
        self.duration = 0
        self.start = start
        self.events = []
    }

    /// Tracks the session uses, in order of appearance.
    public var trackIDs: [UUID] {
        var seen: [UUID] = []
        for id in start.decks.compactMap(\.trackID) + events.compactMap(\.trackID) where !seen.contains(id) {
            seen.append(id)
        }
        return seen
    }

    /// A playhead further than this from where steady playback would have
    /// put it counts as a jump.
    static let seekTolerance = 0.06

    /// The events that turn `old` into `new`, which was observed `elapsed`
    /// seconds later, stamped with `time`.
    public static func changes(
        from old: MixSnapshot, to new: MixSnapshot, time: TimeInterval, elapsed: TimeInterval
    ) -> [SessionEvent] {
        let positions = new.decks.map(\.position)
        var events: [SessionEvent] = []
        func add(_ kind: SessionEvent.Kind, _ index: Int?, _ value: Double, _ value2: Double? = nil, track: UUID? = nil) {
            events.append(SessionEvent(
                time: time, kind: kind, index: index, value: value, value2: value2, trackID: track,
                positions: positions
            ))
        }
        func compare(_ kind: SessionEvent.Kind, _ index: Int?, _ before: Float, _ after: Float) {
            if before != after { add(kind, index, Double(after)) }
        }

        for (index, pair) in zip(old.decks, new.decks).enumerated() {
            let (before, after) = pair
            let loaded = before.trackID != after.trackID
            if loaded { add(.load, index, 0, track: after.trackID) }

            if before.tempoRange != after.tempoRange { add(.tempoRange, index, Double(after.tempoRange)) }
            compare(.tempoSlider, index, before.tempoSlider, after.tempoSlider)
            if before.keyLock != after.keyLock { add(.keyLock, index, after.keyLock ? 1 : 0) }
            compare(.trim, index, before.trim, after.trim)
            compare(.eqLow, index, before.eqLow, after.eqLow)
            compare(.eqMid, index, before.eqMid, after.eqMid)
            compare(.eqHigh, index, before.eqHigh, after.eqHigh)
            compare(.filter, index, before.filter, after.filter)
            compare(.fader, index, before.fader, after.fader)
            if before.effect != after.effect { add(.effect, index, Double(after.effect)) }
            if before.effectEnabled != after.effectEnabled { add(.effectEnabled, index, after.effectEnabled ? 1 : 0) }
            compare(.effectAmount, index, before.effectAmount, after.effectAmount)
            if before.effectBeats != after.effectBeats { add(.effectBeats, index, after.effectBeats) }
            compare(.drums, index, before.drums, after.drums)
            compare(.melody, index, before.melody, after.melody)

            if before.loopStart != after.loopStart || before.loopEnd != after.loopEnd {
                if let start = after.loopStart, let end = after.loopEnd {
                    add(.loop, index, start, end)
                } else {
                    add(.loopOff, index, 0)
                }
            }

            // A loop moves the playhead by itself; replaying the loop does too.
            let expected = before.position + (before.isPlaying ? elapsed * before.tempoRatio : 0)
            let jumped = abs(after.position - expected) > seekTolerance + elapsed / 2
            if loaded || (jumped && !before.hasLoop && !after.hasLoop) {
                add(.seek, index, after.position)
            }
            if before.isPlaying != after.isPlaying { add(after.isPlaying ? .play : .pause, index, after.position) }
        }

        compare(.crossfader, nil, old.crossfader, new.crossfader)
        compare(.master, nil, old.master, new.master)
        if old.graphicEQEnabled != new.graphicEQEnabled { add(.graphicEnabled, nil, new.graphicEQEnabled ? 1 : 0) }
        for (band, pair) in zip(old.graphicEQ, new.graphicEQ).enumerated() where pair.0 != pair.1 {
            add(.graphicBand, band, Double(pair.1))
        }
        return events
    }

    /// Where to put a deck that starts or jumps during a replay so that it
    /// keeps the distance it had to the other deck, whose playhead is not
    /// exactly where it was in the recording. Nil if the other deck has
    /// strayed too far for that to make sense.
    public static func alignedPosition(
        recorded: TimeInterval, recordedOther: TimeInterval, liveOther: TimeInterval,
        ratio: Double, otherRatio: Double
    ) -> TimeInterval? {
        let drift = liveOther - recordedOther
        guard abs(drift) < 1, otherRatio > 0, ratio > 0 else { return nil }
        return max(recorded + drift * ratio / otherRatio, 0)
    }
}
