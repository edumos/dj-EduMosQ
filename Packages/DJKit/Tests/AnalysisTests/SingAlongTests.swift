import Analysis
import XCTest

final class SingAlongTests: XCTestCase {
    // MARK: - The plan

    func testStartsOnTheGridWithWarning() {
        XCTAssertEqual(SingAlong.start(after: 0), 8)
        XCTAssertEqual(SingAlong.start(after: 3.9), 8)
        XCTAssertEqual(SingAlong.start(after: 4.1), 16)
        XCTAssertEqual(SingAlong.start(after: 100), 104)
        XCTAssertEqual(SingAlong.start(after: -6), 0)
    }

    func testOneCut() {
        let plan = SingAlong(startBeat: 16)
        XCTAssertEqual(plan.phase(at: 9), .warning(turn: 0, beatsLeft: 7))
        XCTAssertEqual(plan.phase(at: 16), .singing(turn: 0, progress: 0))
        XCTAssertEqual(plan.phase(at: 20), .singing(turn: 0, progress: 0.5))
        XCTAssertEqual(plan.phase(at: 24), .finished)
        XCTAssertEqual(plan.endBeat, 24)
        XCTAssertFalse(plan.isCut(at: 15.9))
        XCTAssertTrue(plan.isCut(at: 23.9))
        XCTAssertFalse(plan.isCut(at: 24))
    }

    func testDuelTakesTurnsWithMusicBetween() {
        let plan = SingAlong(startBeat: 8, cutBeats: 8, gapBeats: 8, turns: 2)
        XCTAssertEqual(plan.phase(at: 10), .singing(turn: 0, progress: 0.25))
        XCTAssertEqual(plan.phase(at: 17), .playing(turn: 1))
        XCTAssertEqual(plan.phase(at: 21), .warning(turn: 1, beatsLeft: 3))
        XCTAssertEqual(plan.phase(at: 24), .singing(turn: 1, progress: 0))
        XCTAssertEqual(plan.phase(at: 32), .finished)
        XCTAssertEqual(plan.endBeat, 32)
    }

    // MARK: - Lyrics

    func testReadsAnLRCFile() throws {
        let text = """
        [ar:Alguien]
        [ti:Una canción]
        [00:10.00]Primera línea
        [00:14.50] Segunda <00:15.00>línea
        [00:20.00]
        [00:30.00][01:00.00]Estribillo
        sin tiempo: se ignora
        """
        let lyrics = try XCTUnwrap(Lyrics(lrc: text))
        XCTAssertEqual(lyrics.lines.map(\.time), [10, 14.5, 20, 30, 60])
        XCTAssertEqual(lyrics.lines[1].text, "Segunda línea")

        XCTAssertNil(lyrics.moment(at: 5))
        let first = try XCTUnwrap(lyrics.moment(at: 12.25))
        XCTAssertEqual(first.current, "Primera línea")
        XCTAssertEqual(first.next, "Segunda línea")
        XCTAssertEqual(first.progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(first.remaining, 2.25, accuracy: 0.001)
        // The pause shows nothing; the next words skip over it.
        XCTAssertEqual(lyrics.moment(at: 15)?.next, "Estribillo")
        XCTAssertNil(lyrics.moment(at: 25))
        // The last line goes away after a while.
        XCTAssertEqual(lyrics.moment(at: 61)?.current, "Estribillo")
        XCTAssertNil(lyrics.moment(at: 60 + Lyrics.lastLineSeconds + 1))
    }

    func testOffsetAndFilesWithoutWords() throws {
        let shifted = try XCTUnwrap(Lyrics(lrc: "[offset:+500]\n[00:10.00]Hola"))
        XCTAssertEqual(shifted.lines.first?.time, 9.5)
        XCTAssertNil(Lyrics(lrc: "[ar:Nadie]\nnada"))
        XCTAssertNil(Lyrics(lrc: "[00:10.00]\n[00:20.00]"))
        XCTAssertNil(Lyrics(lrc: ""))
        XCTAssertEqual(Lyrics(lrc: "[1:02:03.5]Larga")?.lines.first?.time, 3_723.5)
    }

    // MARK: - The meter

    private func level(ofSineAt frequency: Double, amplitude: Float = 0.3) -> Double {
        let rate = 48_000.0
        var meter = VoiceBandMeter()
        var result = 0.0
        for block in 0..<40 {
            let samples = (0..<1_024).map { index -> Float in
                amplitude * Float(sin(2 * Double.pi * frequency * Double(block * 1_024 + index) / rate))
            }
            result = samples.withUnsafeBufferPointer { meter.process($0, sampleRate: rate) }
        }
        return result
    }

    func testMeterHearsVoicesAndNotTheBass() {
        let bass = level(ofSineAt: 60)
        let voice = level(ofSineAt: 1_200)
        XCTAssertGreaterThan(voice, 0.7)
        XCTAssertLessThan(bass, voice - 0.5)
        XCTAssertGreaterThan(voice, level(ofSineAt: 1_200, amplitude: 0.03))
        XCTAssertEqual(level(ofSineAt: 1_200, amplitude: 0), 0)
    }
}
