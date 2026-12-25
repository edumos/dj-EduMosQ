import MusicLibrary
import XCTest

final class MixSessionTests: XCTestCase {
    private func snapshot() -> MixSnapshot {
        var mix = MixSnapshot(decks: [DeckSnapshot(), DeckSnapshot()])
        mix.graphicEQ = Array(repeating: 0, count: 10)
        return mix
    }

    func testNoChangesWhilePlayingSteadily() {
        var old = snapshot()
        old.decks[0].isPlaying = true
        old.decks[0].position = 10
        old.decks[0].tempoSlider = 0.5 // +4 %
        var new = old
        new.decks[0].position = 10 + 0.033 * 1.04
        XCTAssertEqual(MixSession.changes(from: old, to: new, time: 1, elapsed: 0.033), [])
    }

    func testControlChanges() {
        let old = snapshot()
        var new = old
        new.decks[1].eqLow = -1
        new.decks[1].fader = 0.5
        new.crossfader = 0.25
        new.graphicEQ[3] = 6
        new.graphicEQEnabled = false
        let events = MixSession.changes(from: old, to: new, time: 2, elapsed: 0.033)
        XCTAssertEqual(events.map(\.kind), [.eqLow, .fader, .crossfader, .graphicEnabled, .graphicBand])
        XCTAssertEqual(events[0].index, 1)
        XCTAssertEqual(events[0].value, -1)
        XCTAssertEqual(events[1].value, 0.5)
        XCTAssertNil(events[2].index)
        XCTAssertEqual(events[4].index, 3)
        XCTAssertEqual(events[4].value, 6)
        XCTAssertEqual(events[0].time, 2)
        XCTAssertEqual(events[0].positions, [0, 0])
    }

    func testPlayPauseAndSeek() {
        var old = snapshot()
        old.decks[0].position = 5
        var new = old
        new.decks[0].isPlaying = true
        new.decks[0].position = 5.01
        var events = MixSession.changes(from: old, to: new, time: 0, elapsed: 0.033)
        XCTAssertEqual(events.map(\.kind), [.play])
        XCTAssertEqual(events[0].value, 5.01)

        // A hot cue: the playhead is not where steady playback would put it.
        old = new
        new.decks[0].position = 60
        events = MixSession.changes(from: old, to: new, time: 0, elapsed: 0.033)
        XCTAssertEqual(events.map(\.kind), [.seek])
        XCTAssertEqual(events[0].value, 60)
        XCTAssertEqual(events[0].positions, [60, 0])

        old = new
        new.decks[0].isPlaying = false
        new.decks[0].position = 60.02
        XCTAssertEqual(MixSession.changes(from: old, to: new, time: 0, elapsed: 0.033).map(\.kind), [.pause])
    }

    func testLoopsAndLoads() {
        var old = snapshot()
        old.decks[0].isPlaying = true
        old.decks[0].position = 9.99
        var new = old
        new.decks[0].loopStart = 8
        new.decks[0].loopEnd = 10
        new.decks[0].position = 8.02 // wrapped by the loop: not a seek
        var events = MixSession.changes(from: old, to: new, time: 0, elapsed: 0.033)
        XCTAssertEqual(events.map(\.kind), [.loop])
        XCTAssertEqual(events[0].value, 8)
        XCTAssertEqual(events[0].value2, 10)

        old = new
        new.decks[0].loopStart = nil
        new.decks[0].loopEnd = nil
        new.decks[0].position = 8.05
        XCTAssertEqual(MixSession.changes(from: old, to: new, time: 0, elapsed: 0.033).map(\.kind), [.loopOff])

        let track = UUID()
        old = new
        new.decks[1].trackID = track
        events = MixSession.changes(from: old, to: new, time: 0, elapsed: 0.033)
        XCTAssertEqual(events.map(\.kind), [.load, .seek])
        XCTAssertEqual(events[0].trackID, track)

        var session = MixSession(date: Date(timeIntervalSince1970: 0), start: old)
        session.events = events + events
        XCTAssertEqual(session.trackIDs, [track])
    }

    func testAlignment() {
        // The other deck is 20 ms ahead of the recording: so must this one be.
        XCTAssertEqual(
            MixSession.alignedPosition(recorded: 30, recordedOther: 100, liveOther: 100.02, ratio: 1, otherRatio: 1) ?? 0,
            30.02, accuracy: 1e-9)
        // At different speeds the distance is measured in the other deck's time.
        XCTAssertEqual(
            MixSession.alignedPosition(recorded: 30, recordedOther: 100, liveOther: 100.02, ratio: 1.1, otherRatio: 1) ?? 0,
            30.022, accuracy: 1e-9)
        XCTAssertNil(MixSession.alignedPosition(recorded: 30, recordedOther: 100, liveOther: 105, ratio: 1, otherRatio: 1))
    }

    func testSessionRoundTripsThroughJSON() throws {
        var session = MixSession(date: Date(timeIntervalSince1970: 1_000), start: snapshot())
        session.duration = 12
        session.events = [SessionEvent(time: 1, kind: .fader, index: 0, value: 0.5, positions: [1, 2])]
        let data = try JSONEncoder().encode(session)
        XCTAssertEqual(try JSONDecoder().decode(MixSession.self, from: data), session)
    }
}
