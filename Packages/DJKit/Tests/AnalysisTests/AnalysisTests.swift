import Analysis
import XCTest

final class AnalysisTests: XCTestCase {
    func testCamelotNotation() {
        let expected: [(tonic: Int, minor: Bool, camelot: String, name: String)] = [
            (0, false, "8B", "C"), (7, false, "9B", "G"), (5, false, "7B", "F"),
            (11, false, "1B", "B"), (4, false, "12B", "E"), (3, false, "5B", "E♭"),
            (9, true, "8A", "Am"), (4, true, "9A", "Em"), (2, true, "7A", "Dm"),
            (8, true, "1A", "G♯m"), (1, true, "12A", "C♯m"), (0, true, "5A", "Cm"),
        ]
        for item in expected {
            let key = MusicalKey(tonic: item.tonic, isMinor: item.minor)
            XCTAssertEqual(key.camelot, item.camelot)
            XCTAssertEqual(key.name, item.name)
        }
    }

    func testAnalyserIndex() {
        XCTAssertEqual(MusicalKey(analyserIndex: 0), MusicalKey(tonic: 0, isMinor: false))
        XCTAssertEqual(MusicalKey(analyserIndex: 21), MusicalKey(tonic: 9, isMinor: true))
        XCTAssertNil(MusicalKey(analyserIndex: -1))
        XCTAssertNil(MusicalKey(analyserIndex: 24))
    }

    func testHarmonicCompatibility() {
        let aMinor = MusicalKey(tonic: 9, isMinor: true) // 8A
        XCTAssertTrue(aMinor.isCompatible(with: aMinor))
        XCTAssertTrue(aMinor.isCompatible(with: MusicalKey(tonic: 0, isMinor: false))) // 8B
        XCTAssertTrue(aMinor.isCompatible(with: MusicalKey(tonic: 4, isMinor: true))) // 9A
        XCTAssertTrue(aMinor.isCompatible(with: MusicalKey(tonic: 2, isMinor: true))) // 7A
        XCTAssertFalse(aMinor.isCompatible(with: MusicalKey(tonic: 7, isMinor: false))) // 9B
        XCTAssertFalse(aMinor.isCompatible(with: MusicalKey(tonic: 11, isMinor: true))) // 10A
        // The wheel wraps: 12A and 1A are neighbours.
        XCTAssertTrue(MusicalKey(tonic: 1, isMinor: true).isCompatible(with: MusicalKey(tonic: 8, isMinor: true)))
    }

    func testWaveformReduction() {
        let waveform = WaveformData(
            columnsPerSecond: 150,
            low: [1, 9, 2, 3, 8, 4, 5],
            mid: [0, 0, 7, 0, 0, 0, 6],
            high: [5, 4, 3, 2, 1, 0, 0]
        )
        let reduced = waveform.reduced(toAtMost: 3)
        XCTAssertEqual(reduced.low, [9, 8, 5])
        XCTAssertEqual(reduced.mid, [7, 0, 6])
        XCTAssertEqual(reduced.high, [5, 2, 0])
        XCTAssertEqual(reduced.columnsPerSecond, 50)
        XCTAssertEqual(waveform.reduced(toAtMost: 100), waveform)
    }

    func testInterleavedInit() {
        let bytes: [UInt8] = [1, 2, 3, 4, 5, 6]
        let waveform = bytes.withUnsafeBufferPointer { WaveformData(columnsPerSecond: 150, interleaved: $0) }
        XCTAssertEqual(waveform.low, [1, 4])
        XCTAssertEqual(waveform.mid, [2, 5])
        XCTAssertEqual(waveform.high, [3, 6])
    }

    // MARK: - Transition advice

    /// 120 BPM, first beat at 0: a beat is 0.5 s and a 32-beat phrase 16 s.
    private func deck(
        position: TimeInterval = 0, duration: TimeInterval = 160, bpm: Double? = 120,
        ratio: Double = 1, keyLock: Bool = true, key: MusicalKey? = nil
    ) -> TransitionDeck {
        TransitionDeck(
            position: position, duration: duration, bpm: bpm, firstBeat: 0, tempoRatio: ratio,
            keyLock: keyLock, key: key
        )
    }

    func testTransitionPhraseCountdown() {
        let advice = TransitionAdvisor.advise(outgoing: deck(position: 10), incoming: deck())
        XCTAssertEqual(advice.beatsToNextPhrase ?? 0, 12, accuracy: 1e-9)
        XCTAssertEqual(advice.nextPhraseTime ?? 0, 16, accuracy: 1e-9)
        XCTAssertEqual(advice.secondsToNextPhrase ?? 0, 6, accuracy: 1e-9)
        XCTAssertEqual(advice.lastEntryTime ?? 0, 144, accuracy: 1e-9)
        XCTAssertEqual(advice.phrasesLeft, 9)
        XCTAssertEqual(advice.timing, .wait)

        XCTAssertEqual(TransitionAdvisor.advise(outgoing: deck(position: 13), incoming: deck()).timing, .soon)
        XCTAssertEqual(TransitionAdvisor.advise(outgoing: deck(position: 15.9), incoming: deck()).timing, .now)
        XCTAssertEqual(TransitionAdvisor.advise(outgoing: deck(position: 16.2), incoming: deck()).timing, .now)
        XCTAssertEqual(TransitionAdvisor.advise(outgoing: deck(position: 17), incoming: deck()).timing, .wait)
    }

    func testTransitionNearTheEnd() {
        // The last useful entry is at 144 s; after it, it is too late.
        XCTAssertEqual(TransitionAdvisor.advise(outgoing: deck(position: 144.2), incoming: deck()).timing, .now)
        let late = TransitionAdvisor.advise(outgoing: deck(position: 150), incoming: deck())
        XCTAssertEqual(late.timing, .late)
        XCTAssertEqual(late.phrasesLeft, 0)
        // A track shorter than two phrases has no entry point at all.
        let short = TransitionAdvisor.advise(outgoing: deck(position: 1, duration: 12), incoming: deck())
        XCTAssertNil(short.lastEntryTime)
        XCTAssertEqual(short.timing, .late)
    }

    func testTransitionSpeedAndPhraseLength() {
        let fast = TransitionAdvisor.advise(outgoing: deck(position: 10, ratio: 1.5), incoming: deck())
        XCTAssertEqual(fast.secondsToNextPhrase ?? 0, 4, accuracy: 1e-9)
        let sixteen = TransitionAdvisor.advise(outgoing: deck(position: 10), incoming: deck(), phraseBeats: 16)
        XCTAssertEqual(sixteen.beatsToNextPhrase ?? 0, 12, accuracy: 1e-9)
        let short = TransitionAdvisor.advise(outgoing: deck(position: 9), incoming: deck(), phraseBeats: 16)
        XCTAssertEqual(short.beatsToNextPhrase ?? 0, 14, accuracy: 1e-9)
        let noGrid = TransitionAdvisor.advise(outgoing: deck(bpm: nil), incoming: deck())
        XCTAssertEqual(noGrid.timing, .unknown)
        XCTAssertNil(noGrid.beatsToNextPhrase)
    }

    func testTransitionTempo() {
        let same = TransitionAdvisor.advise(outgoing: deck(), incoming: deck())
        XCTAssertTrue(same.tempoMatched)
        let faster = TransitionAdvisor.advise(outgoing: deck(), incoming: deck(bpm: 126))
        XCTAssertEqual(faster.tempoDifferencePercent ?? 0, 5, accuracy: 1e-9)
        XCTAssertFalse(faster.tempoMatched)
        // Half time counts as the same tempo.
        XCTAssertTrue(TransitionAdvisor.advise(outgoing: deck(), incoming: deck(bpm: 60)).tempoMatched)
        // The tempo fader is taken into account.
        XCTAssertTrue(TransitionAdvisor.advise(outgoing: deck(), incoming: deck(bpm: 100, ratio: 1.2)).tempoMatched)
        XCTAssertNil(TransitionAdvisor.advise(outgoing: deck(), incoming: deck(bpm: nil)).tempoDifferencePercent)
    }

    func testTransitionHarmony() {
        let aMinor = MusicalKey(tonic: 9, isMinor: true)
        let eMinor = MusicalKey(tonic: 4, isMinor: true)
        let bFlatMinor = MusicalKey(tonic: 10, isMinor: true)
        XCTAssertEqual(
            TransitionAdvisor.advise(outgoing: deck(key: aMinor), incoming: deck(key: eMinor)).harmony, .compatible)
        XCTAssertEqual(
            TransitionAdvisor.advise(outgoing: deck(key: aMinor), incoming: deck(key: bFlatMinor)).harmony, .clash)
        XCTAssertEqual(TransitionAdvisor.advise(outgoing: deck(key: aMinor), incoming: deck()).harmony, .unknown)
        // Without key lock, 6 % faster sounds a semitone higher.
        let shifted = TransitionAdvisor.advise(
            outgoing: deck(key: bFlatMinor), incoming: deck(ratio: 1.06, keyLock: false, key: aMinor))
        XCTAssertEqual(shifted.incomingKey, bFlatMinor)
        XCTAssertEqual(shifted.harmony, .compatible)
        XCTAssertEqual(aMinor.transposed(by: -10), MusicalKey(tonic: 11, isMinor: true))
    }
}
