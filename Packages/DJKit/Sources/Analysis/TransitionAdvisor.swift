import Foundation

/// What the transition advisor needs to know about one deck.
public struct TransitionDeck: Equatable, Sendable {
    /// Playhead and length, in track time.
    public var position: TimeInterval
    public var duration: TimeInterval
    /// Tempo of the file, before the tempo fader.
    public var bpm: Double?
    public var firstBeat: TimeInterval
    /// Playback speed: 1 = as recorded.
    public var tempoRatio: Double
    public var keyLock: Bool
    public var key: MusicalKey?

    public init(
        position: TimeInterval, duration: TimeInterval, bpm: Double?, firstBeat: TimeInterval,
        tempoRatio: Double, keyLock: Bool, key: MusicalKey?
    ) {
        self.position = position
        self.duration = duration
        self.bpm = bpm
        self.firstBeat = firstBeat
        self.tempoRatio = tempoRatio
        self.keyLock = keyLock
        self.key = key
    }

    /// Tempo as it sounds now.
    public var soundingBPM: Double? {
        guard let bpm, bpm > 0, tempoRatio > 0 else { return nil }
        return bpm * tempoRatio
    }

    /// Key as it sounds now: without key lock, speed moves the pitch.
    public var soundingKey: MusicalKey? {
        guard let key else { return nil }
        guard !keyLock, tempoRatio > 0 else { return key }
        return key.transposed(by: Int((12 * log2(tempoRatio)).rounded()))
    }
}

/// How well two decks fit, and when to bring the second one in.
public struct TransitionAdvice: Equatable, Sendable {
    public enum Harmony: Equatable, Sendable {
        case compatible, clash, unknown
    }

    public enum Timing: Equatable, Sendable {
        /// The next phrase is still some way off.
        case wait
        /// The next phrase starts within eight beats.
        case soon
        /// A phrase is starting: bring the other deck in.
        case now
        /// Too close to the end to mix over a whole phrase.
        case late
        /// The playing track has no beat grid.
        case unknown
    }

    public var harmony: Harmony
    public var outgoingKey: MusicalKey?
    public var incomingKey: MusicalKey?

    /// How much faster (+) or slower (−) the incoming deck sounds, in percent,
    /// once tempos an octave apart are folded together.
    public var tempoDifferencePercent: Double?
    public var tempoMatched: Bool

    public var phraseBeats: Int
    /// Beats until the playing track starts its next phrase.
    public var beatsToNextPhrase: Double?
    /// Where that phrase starts, in the playing track's time.
    public var nextPhraseTime: TimeInterval?
    /// Real seconds until then, at the current speed.
    public var secondsToNextPhrase: TimeInterval?
    /// The last phrase start that still leaves one whole phrase to mix over.
    public var lastEntryTime: TimeInterval?
    /// Whole phrases left once the next one starts.
    public var phrasesLeft: Int?
    public var timing: Timing
}

public enum TransitionAdvisor {
    /// Tempo differences below this count as matched, in percent.
    public static let matchedTolerance = 0.15

    /// Advice for mixing `incoming` into `outgoing`, the deck that is playing.
    /// Phrases are counted from the playing track's first beat.
    public static func advise(
        outgoing: TransitionDeck, incoming: TransitionDeck, phraseBeats: Int = 32
    ) -> TransitionAdvice {
        let phrase = max(phraseBeats, 1)
        let outgoingKey = outgoing.soundingKey
        let incomingKey = incoming.soundingKey
        var harmony = TransitionAdvice.Harmony.unknown
        if let outgoingKey, let incomingKey {
            harmony = outgoingKey.isCompatible(with: incomingKey) ? .compatible : .clash
        }

        var difference: Double?
        if let from = outgoing.soundingBPM, let to = incoming.soundingBPM {
            var ratio = to / from
            while ratio > 1.42 { ratio /= 2 }
            while ratio < 0.71 { ratio *= 2 }
            difference = (ratio - 1) * 100
        }

        var advice = TransitionAdvice(
            harmony: harmony, outgoingKey: outgoingKey, incomingKey: incomingKey,
            tempoDifferencePercent: difference,
            tempoMatched: difference.map { abs($0) < matchedTolerance } ?? false,
            phraseBeats: phrase, beatsToNextPhrase: nil, nextPhraseTime: nil,
            secondsToNextPhrase: nil, lastEntryTime: nil, phrasesLeft: nil, timing: .unknown
        )

        guard let bpm = outgoing.bpm, bpm > 0, outgoing.duration > 0, outgoing.tempoRatio > 0 else {
            return advice
        }
        let beat = 60 / bpm
        let length = Double(phrase)
        let beatPosition = (outgoing.position - outgoing.firstBeat) / beat
        let totalBeats = (outgoing.duration - outgoing.firstBeat) / beat

        // Before the first beat, the first phrase is the next one.
        let nextBoundary = beatPosition < 0 ? 0 : (floor(beatPosition / length) + 1) * length
        let sinceBoundary = beatPosition < 0 ? Double.infinity : beatPosition - (nextBoundary - length)
        let lastEntry = (floor(totalBeats / length) - 1) * length

        if lastEntry >= 0 {
            advice.lastEntryTime = outgoing.firstBeat + lastEntry * beat
        }
        if nextBoundary <= totalBeats {
            let beatsToNext = nextBoundary - beatPosition
            advice.beatsToNextPhrase = beatsToNext
            advice.nextPhraseTime = outgoing.firstBeat + nextBoundary * beat
            advice.secondsToNextPhrase = beatsToNext * beat / outgoing.tempoRatio
            advice.phrasesLeft = max(Int(floor((totalBeats - nextBoundary) / length)), 0)
        }

        // A phrase that has just started is still a good moment, as long as
        // a whole phrase is left after it.
        let startedBoundary = nextBoundary - length
        if sinceBoundary < 1, startedBoundary <= lastEntry {
            advice.timing = .now
        } else if nextBoundary > lastEntry {
            advice.timing = .late
        } else if let beatsToNext = advice.beatsToNextPhrase, beatsToNext <= 0.5 {
            advice.timing = .now
        } else if let beatsToNext = advice.beatsToNextPhrase, beatsToNext <= 8 {
            advice.timing = .soon
        } else {
            advice.timing = .wait
        }
        return advice
    }
}
