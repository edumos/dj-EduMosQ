import Analysis
import MusicLibrary
import XCTest

final class StyleLearnerTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()

    private func event(_ time: TimeInterval, _ kind: SessionEvent.Kind, _ index: Int?, _ value: Double = 0) -> SessionEvent {
        SessionEvent(time: time, kind: kind, index: index, value: value)
    }

    /// Deck A playing; deck B comes in at `start` and A leaves `seconds` later.
    private func session(blendFrom start: TimeInterval, seconds: TimeInterval, moves: [SessionEvent] = []) -> MixSession {
        var a = DeckSnapshot()
        a.trackID = first
        a.isPlaying = true
        var b = DeckSnapshot()
        b.trackID = second
        var session = MixSession(date: Date(timeIntervalSince1970: 0), start: MixSnapshot(decks: [a, b]))
        session.events = ([event(start, .play, 1), event(start + seconds, .pause, 0)] + moves)
            .sorted { $0.time < $1.time }
        session.duration = start + seconds + 10
        return session
    }

    private func bpm(_ id: UUID) -> Double? { 120 }

    func testFindsABlendAndMeasuresIt() {
        // 16 seconds at 120 BPM are 32 beats; the bass went half way through.
        let moves = [event(18, .eqLow, 0, -1), event(20, .filter, 0, 0.6)]
        let found = StyleLearner.transitions(in: session(blendFrom: 10, seconds: 16, moves: moves), bpm: bpm)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].seconds, 16, accuracy: 0.001)
        XCTAssertEqual(found[0].beats ?? 0, 32, accuracy: 0.001)
        XCTAssertTrue(found[0].cutBass)
        XCTAssertEqual(found[0].swapPoint ?? 0, 0.5, accuracy: 0.001)
        XCTAssertTrue(found[0].filtered)
    }

    func testCrossfaderAndFadersEndABlendToo() {
        var plain = session(blendFrom: 10, seconds: 500)
        plain.events = [event(10, .play, 1), event(30, .crossfader, nil, 1)]
        XCTAssertEqual(StyleLearner.transitions(in: plain, bpm: bpm).first?.seconds ?? 0, 20, accuracy: 0.001)

        plain.events = [event(10, .play, 1), event(18, .fader, 0, 0)]
        let found = StyleLearner.transitions(in: plain, bpm: bpm)
        XCTAssertEqual(found.first?.seconds ?? 0, 8, accuracy: 0.001)
        XCTAssertEqual(found.first?.cutBass, false)
        XCTAssertNil(found.first?.swapPoint)
    }

    func testCutsAndFalseStartsAreNotBlends() {
        // The old track stopped at once: a cut.
        XCTAssertTrue(StyleLearner.transitions(in: session(blendFrom: 10, seconds: 0.5), bpm: bpm).isEmpty)
        // The new track was stopped again: nothing was mixed.
        var tried = session(blendFrom: 10, seconds: 500)
        tried.events = [event(10, .play, 1), event(20, .pause, 1)]
        XCTAssertTrue(StyleLearner.transitions(in: tried, bpm: bpm).isEmpty)
    }

    func testTasteNeedsEnoughOfTheDJsOwnMixing() {
        let one = session(blendFrom: 10, seconds: 16)
        XCTAssertNil(StyleLearner.taste(from: [one, one], bpm: bpm))

        var automatic = one
        automatic.usedAutomix = true
        XCTAssertNil(StyleLearner.taste(from: [one, one, automatic, automatic], bpm: bpm))
    }

    func testTasteIsTheUsualWayOfMixing() throws {
        let swap = [event(22, .eqLow, 0, -1)]
        let sessions = [
            session(blendFrom: 10, seconds: 16, moves: swap),
            session(blendFrom: 10, seconds: 16, moves: swap),
            session(blendFrom: 10, seconds: 15),
            session(blendFrom: 10, seconds: 31, moves: [event(20, .filter, 0, -0.8)]),
        ]
        let taste = try XCTUnwrap(StyleLearner.taste(from: sessions, bpm: bpm))
        XCTAssertEqual(taste.transitions, 4)
        XCTAssertEqual(taste.blendBeats, 32)
        XCTAssertTrue(taste.swapsBass)
        XCTAssertFalse(taste.filtersOut)
        // Too few swaps to say when: the default stays.
        XCTAssertEqual(taste.swapPoint, 0.5)

        // Without tempos the length is unknown, the rest is still learned.
        let blind = try XCTUnwrap(StyleLearner.taste(from: sessions) { _ in nil })
        XCTAssertNil(blind.blendBeats)
        XCTAssertTrue(blind.swapsBass)
    }

    func testPlannerFollowsTheTaste() {
        let plain = TransitionPlanner.controls(style: .bassSwap, progress: 0.4)
        XCTAssertEqual(plain.incomingLow, -1)

        let early = MixTaste(swapPoint: 0.3)
        XCTAssertEqual(TransitionPlanner.controls(style: .bassSwap, progress: 0.4, taste: early).incomingLow, 0)

        let noSwap = MixTaste(swapsBass: false, filtersOut: true)
        let late = TransitionPlanner.controls(style: .bassSwap, progress: 0.9, taste: noSwap)
        XCTAssertEqual(late.outgoingLow, 0)
        XCTAssertGreaterThan(late.outgoingFilter, 0.4)
        // Stems still swap: that is what keeps two melodies apart.
        XCTAssertEqual(TransitionPlanner.controls(style: .stemSwap, progress: 0.9, taste: noSwap).outgoingLow, -1)
    }
}
