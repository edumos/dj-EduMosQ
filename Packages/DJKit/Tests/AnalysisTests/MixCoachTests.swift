import Analysis
import XCTest

final class MixCoachTests: XCTestCase {
    /// 120 BPM: a beat lasts half a second.
    private func deck(
        playing: Bool = true, position: TimeInterval = 0, bpm: Double? = 120, ratio: Double = 1, level: Double = 1
    ) -> CoachDeck {
        CoachDeck(isPlaying: playing, position: position, bpm: bpm, firstBeat: 0, tempoRatio: ratio, level: level)
    }

    func testMeasurements() {
        var coach = MixCoach(challenge: .holdBeats)
        coach.update(decks: [deck(position: 10), deck(position: 20.02, bpm: 126)], elapsed: 0.1)
        XCTAssertEqual(coach.status.tempoDifferencePercent ?? 0, 5, accuracy: 1e-9)
        // Deck B at 126 BPM, 20.02 s: beat 42.042. Deck A: beat 20. B is 0.042 beats ahead.
        XCTAssertEqual(coach.status.beatOffsetMilliseconds ?? 0, -21, accuracy: 1e-6)
        XCTAssertFalse(coach.status.isOnBeat) // tempos differ too much

        coach.update(decks: [deck(position: 10), deck(bpm: nil)], elapsed: 0.1)
        XCTAssertNil(coach.status.beatOffsetMilliseconds)
        XCTAssertEqual(coach.status.phase, .waiting(.loadBothTracks))
    }

    func testMatchTempoNeedsToHold() {
        var coach = MixCoach(challenge: .matchTempo)
        coach.update(decks: [deck(), deck(bpm: 100, ratio: 1.2)], elapsed: 1.5)
        XCTAssertEqual(coach.status.phase, .running)
        XCTAssertEqual(coach.status.progress, 0.75, accuracy: 1e-9)
        coach.update(decks: [deck(), deck(bpm: 100, ratio: 1.1)], elapsed: 0.1)
        XCTAssertEqual(coach.status.progress, 0)
        coach.update(decks: [deck(), deck(bpm: 100, ratio: 1.2)], elapsed: 2)
        XCTAssertEqual(coach.status.phase, .passed(score: 100))
    }

    func testHoldBeats() {
        var coach = MixCoach(challenge: .holdBeats)
        coach.update(decks: [deck(), deck(playing: false)], elapsed: 1)
        XCTAssertEqual(coach.status.phase, .waiting(.playBothDecks))
        // Eight beats on the beat, then a slip, then sixteen more.
        coach.update(decks: [deck(position: 4), deck(position: 8.01)], elapsed: 4)
        XCTAssertEqual(coach.status.progress, 0.5, accuracy: 1e-9)
        XCTAssertTrue(coach.status.isOnBeat)
        coach.update(decks: [deck(position: 5), deck(position: 9.2)], elapsed: 1)
        XCTAssertEqual(coach.status.progress, 0)
        coach.update(decks: [deck(position: 13), deck(position: 17)], elapsed: 8)
        XCTAssertEqual(coach.status.phase, .passed(score: 100))
        // Once finished, the verdict stays.
        coach.update(decks: [deck(playing: false), deck(playing: false)], elapsed: 1)
        XCTAssertEqual(coach.status.phase, .passed(score: 100))
    }

    func testPhraseEntry() {
        var coach = MixCoach(challenge: .phraseEntry)
        coach.update(decks: [deck(playing: false), deck(playing: false)], elapsed: 0.1)
        XCTAssertEqual(coach.status.phase, .waiting(.playOneDeck))
        coach.update(decks: [deck(position: 7), deck(playing: false)], elapsed: 0.1)
        XCTAssertEqual(coach.status.phase, .running)
        // Beat 16.4 of deck A: 0.4 beats after a phrase.
        coach.update(decks: [deck(position: 8.2), deck(position: 0.01)], elapsed: 0.1)
        XCTAssertEqual(coach.status.phase, .passed(score: 80))

        var late = MixCoach(challenge: .phraseEntry)
        late.update(decks: [deck(playing: false), deck(position: 3)], elapsed: 0.1)
        late.update(decks: [deck(), deck(position: 10)], elapsed: 0.1) // beat 20 of deck B
        XCTAssertEqual(late.status.phase, .failed(.offPhrase(beats: 4)))
    }

    func testFullMix() {
        var coach = MixCoach(challenge: .fullMix)
        coach.update(decks: [deck(), deck()], elapsed: 0.1)
        XCTAssertEqual(coach.status.phase, .waiting(.onlyOneDeckAudible))
        coach.update(decks: [deck(), deck(level: 0)], elapsed: 0.1)
        XCTAssertEqual(coach.status.phase, .running)
        // Twelve beats together on the beat, four off it, then deck A fades out.
        coach.update(decks: [deck(position: 6), deck(position: 6)], elapsed: 6)
        coach.update(decks: [deck(position: 8), deck(position: 8.2)], elapsed: 2)
        XCTAssertEqual(coach.status.progress, 1)
        coach.update(decks: [deck(position: 9, level: 0), deck(position: 9)], elapsed: 1)
        XCTAssertEqual(coach.status.phase, .passed(score: 75))
        XCTAssertEqual(MixCoach.stars(forScore: 75), 2)

        var short = MixCoach(challenge: .fullMix)
        short.update(decks: [deck(level: 0), deck()], elapsed: 0.1)
        short.update(decks: [deck(), deck()], elapsed: 2)
        short.update(decks: [deck(), deck(playing: false)], elapsed: 0.1)
        XCTAssertEqual(short.status.phase, .failed(.tooShort(beats: 4)))
    }

    // MARK: - Room correction

    func testRoomCorrectionEvensOutTheBands() {
        let quiet = Array(repeating: -80.0, count: 10)
        //            31   62  125  250  500   1k   2k   4k   8k  16k
        let signal = [-52, -40, -40, -34, -40, -40, -43.2, -40, -40, -70.0]
        let curve = RoomCorrection.curve(signal: signal, floor: quiet)
        // Reference: mean of 125 Hz … 8 kHz = -39.6 dB.
        XCTAssertEqual(curve, [3, 0.5, 0.5, -5.5, 0.5, 0.5, 3.5, 0.5, 0.5, 3])
    }

    func testRoomCorrectionIgnoresBandsLostInNoise() {
        var floor = Array(repeating: -80.0, count: 10)
        var signal = Array(repeating: -40.0, count: 10)
        signal[0] = -60
        floor[0] = -58 // the 31 Hz band is all room rumble
        signal[5] = -30
        // Reference: (6 × -40 - 30) / 7 = -38.57 dB.
        XCTAssertEqual(
            RoomCorrection.curve(signal: signal, floor: floor),
            [0, 1.5, 1.5, 1.5, 1.5, -8.5, 1.5, 1.5, 1.5, 1.5])

        // Too quiet everywhere: nothing can be said.
        XCTAssertNil(RoomCorrection.curve(signal: Array(repeating: -78.0, count: 10), floor: floor))
        XCTAssertNil(RoomCorrection.curve(signal: [0, 0], floor: [0, 0]))
    }
}
