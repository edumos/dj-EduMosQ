import Foundation

/// What the coach needs to know about one deck.
public struct CoachDeck: Equatable, Sendable {
    public var isPlaying: Bool
    public var position: TimeInterval
    /// Tempo of the file, before the tempo fader.
    public var bpm: Double?
    public var firstBeat: TimeInterval
    public var tempoRatio: Double
    /// How loud the deck reaches the master: channel fader times crossfader, 0…1.
    public var level: Double

    public init(
        isPlaying: Bool, position: TimeInterval, bpm: Double?, firstBeat: TimeInterval,
        tempoRatio: Double, level: Double
    ) {
        self.isPlaying = isPlaying
        self.position = position
        self.bpm = bpm
        self.firstBeat = firstBeat
        self.tempoRatio = tempoRatio
        self.level = level
    }

    var soundingBPM: Double? {
        guard let bpm, bpm > 0, tempoRatio > 0 else { return nil }
        return bpm * tempoRatio
    }

    var beatPosition: Double? {
        guard let bpm, bpm > 0 else { return nil }
        return (position - firstBeat) * bpm / 60
    }
}

public enum CoachChallenge: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Bring both decks to the same tempo.
    case matchTempo
    /// Keep both decks on the beat for sixteen beats.
    case holdBeats
    /// Start the second deck on a phrase of the first.
    case phraseEntry
    /// Mix from one deck to the other, on the beat, over sixteen beats or more.
    case fullMix

    public var id: String { rawValue }
}

public struct CoachStatus: Equatable, Sendable {
    public enum Hint: Equatable, Sendable {
        case loadBothTracks, playOneDeck, playBothDecks, onlyOneDeckAudible
    }

    public enum Failure: Equatable, Sendable {
        /// The second deck came in this many beats away from a phrase.
        case offPhrase(beats: Double)
        /// Both decks sounded together for only this many beats.
        case tooShort(beats: Int)
    }

    public enum Phase: Equatable, Sendable {
        case waiting(Hint)
        case running
        case passed(score: Int)
        case failed(Failure)
    }

    public var phase: Phase
    /// 0…1 towards the goal.
    public var progress: Double
    /// How far deck B's beats are behind (+) or ahead of (−) deck A's.
    public var beatOffsetMilliseconds: Double?
    /// How much faster (+) or slower (−) deck B sounds than deck A, in percent.
    public var tempoDifferencePercent: Double?
    public var isOnBeat: Bool
}

/// Judges how a mixing exercise is going. Feed it the decks' state regularly.
public struct MixCoach: Sendable {
    /// Beat offsets within this many seconds sound as one.
    public static let beatTolerance = 0.035
    public static let tempoTolerancePercent = 0.1
    public static let phraseBeats = 16.0
    public static let goalBeats = 16.0
    static let holdSeconds = 2.0
    static let audible = 0.1

    public let challenge: CoachChallenge
    public private(set) var status = CoachStatus(
        phase: .waiting(.loadBothTracks), progress: 0, beatOffsetMilliseconds: nil,
        tempoDifferencePercent: nil, isOnBeat: false
    )

    private var held = 0.0
    private var beats = 0.0
    private var beatsOnBeat = 0.0
    private var outgoing: Int?
    private var wasPlaying: [Bool] = []
    private var isFinished = false

    public init(challenge: CoachChallenge) {
        self.challenge = challenge
    }

    public static func stars(forScore score: Int) -> Int {
        score >= 90 ? 3 : score >= 70 ? 2 : score >= 50 ? 1 : 0
    }

    /// `decks` must hold deck A and deck B; `elapsed` is the time since the
    /// previous update.
    public mutating func update(decks: [CoachDeck], elapsed: TimeInterval) {
        guard decks.count == 2 else { return }
        let a = decks[0], b = decks[1]
        defer { wasPlaying = decks.map(\.isPlaying) }

        var beatSeconds: Double?
        status.tempoDifferencePercent = nil
        status.beatOffsetMilliseconds = nil
        status.isOnBeat = false
        if let tempoA = a.soundingBPM, let tempoB = b.soundingBPM,
           let beatA = a.beatPosition, let beatB = b.beatPosition {
            var ratio = tempoB / tempoA
            while ratio > 1.42 { ratio /= 2 }
            while ratio < 0.71 { ratio *= 2 }
            let difference = (ratio - 1) * 100
            var offset = beatA - beatB
            offset -= offset.rounded()
            let seconds = 60 / tempoA
            beatSeconds = seconds
            status.tempoDifferencePercent = difference
            status.beatOffsetMilliseconds = offset * seconds * 1000
            status.isOnBeat = a.isPlaying && b.isPlaying
                && abs(offset * seconds) <= Self.beatTolerance && abs(difference) <= 0.5
        }
        guard !isFinished else { return }
        guard let beatSeconds, let difference = status.tempoDifferencePercent else {
            status.phase = .waiting(.loadBothTracks)
            status.progress = 0
            return
        }
        let beatsElapsed = max(elapsed, 0) / beatSeconds

        switch challenge {
        case .matchTempo:
            held = abs(difference) < Self.tempoTolerancePercent ? held + max(elapsed, 0) : 0
            status.phase = .running
            status.progress = min(held / Self.holdSeconds, 1)
            if held >= Self.holdSeconds { finish(.passed(score: 100)) }

        case .holdBeats:
            guard a.isPlaying, b.isPlaying else {
                beats = 0
                status.phase = .waiting(.playBothDecks)
                status.progress = 0
                return
            }
            beats = status.isOnBeat ? beats + beatsElapsed : 0
            status.phase = .running
            status.progress = min(beats / Self.goalBeats, 1)
            if beats >= Self.goalBeats { finish(.passed(score: 100)) }

        case .phraseEntry:
            let playing = decks.filter(\.isPlaying).count
            if playing == 0 {
                outgoing = nil
                status.phase = .waiting(.playOneDeck)
            } else if playing == 1 {
                outgoing = a.isPlaying ? 0 : 1
                status.phase = .running
            } else if let outgoing, wasPlaying.count == 2, !wasPlaying[1 - outgoing],
                      let beat = decks[outgoing].beatPosition {
                // The other deck has just come in: how far from a phrase?
                let phrase = beat / Self.phraseBeats
                let distance = abs(phrase - phrase.rounded()) * Self.phraseBeats
                if distance <= 1 {
                    finish(.passed(score: Int((100 - 50 * distance).rounded())))
                } else {
                    finish(.failed(.offPhrase(beats: distance)))
                }
            } else if outgoing == nil {
                status.phase = .waiting(.playOneDeck)
            }

        case .fullMix:
            let heard = decks.map { $0.isPlaying && $0.level > Self.audible }
            guard let from = outgoing else {
                if heard[0] != heard[1] {
                    outgoing = heard[0] ? 0 : 1
                    status.phase = .running
                } else {
                    status.phase = .waiting(.onlyOneDeckAudible)
                }
                status.progress = 0
                return
            }
            status.phase = .running
            if heard[0], heard[1] {
                beats += beatsElapsed
                if status.isOnBeat { beatsOnBeat += beatsElapsed }
                status.progress = min(beats / Self.goalBeats, 1)
            } else if !heard[from], heard[1 - from], beats > 0 {
                if beats < Self.goalBeats {
                    finish(.failed(.tooShort(beats: Int(beats))))
                } else {
                    finish(.passed(score: Int((100 * beatsOnBeat / beats).rounded())))
                }
            } else if !heard[from], !heard[1 - from] {
                // Everything stopped: start over.
                outgoing = nil
                beats = 0
                beatsOnBeat = 0
                status.progress = 0
            }
        }
    }

    private mutating func finish(_ phase: CoachStatus.Phase) {
        isFinished = true
        status.phase = phase
        if case .passed = phase { status.progress = 1 }
    }
}
