import MusicLibrary
import XCTest

final class AutomixTests: XCTestCase {
    private let tracks = (0..<4).map { _ in UUID() }

    private func decks(_ a: (Bool, Double), _ b: (Bool, Double)) -> [AutomixDeckState] {
        [AutomixDeckState(isPlaying: a.0, remaining: a.1), AutomixDeckState(isPlaying: b.0, remaining: b.1)]
    }

    private let idle = (false, 0.0)

    func testPlaysAQueueAcrossBothDecks() {
        var automix = Automix()
        automix.settings.transitionSeconds = 10
        XCTAssertFalse(automix.isRunning)

        // Nothing playing: the first track goes to deck 0.
        XCTAssertEqual(automix.start(queue: Array(tracks.prefix(3)), decks: decks(idle, idle)), [.load(tracks[0], deck: 0)])
        XCTAssertEqual(automix.phase, .starting(deck: 0))
        XCTAssertEqual(automix.upNext, tracks[0])
        XCTAssertEqual(automix.tick(decks: decks(idle, idle)), []) // still loading

        automix.loadFinished(track: tracks[0], deck: 0, success: true)
        XCTAssertEqual(
            automix.tick(decks: decks(idle, idle)),
            [.crossfader(-1), .play(deck: 0, matching: nil)]
        )
        XCTAssertEqual(automix.phase, .playing(deck: 0))

        // The next track is prepared on the other deck straight away.
        XCTAssertEqual(automix.tick(decks: decks((true, 200), idle)), [.load(tracks[1], deck: 1)])
        XCTAssertEqual(automix.upNext, tracks[1])
        automix.loadFinished(track: tracks[1], deck: 1, success: true)
        XCTAssertEqual(automix.tick(decks: decks((true, 100), (false, 180))), []) // not time yet

        // Ten seconds from the end the crossfade begins, tempo matched.
        XCTAssertEqual(automix.tick(decks: decks((true, 10), (false, 180))), [.play(deck: 1, matching: 0)])
        XCTAssertEqual(automix.phase, .mixing(from: 0, to: 1))
        XCTAssertEqual(automix.upNext, tracks[2])
        XCTAssertEqual(automix.tick(decks: decks((true, 7.5), (true, 177.5))), [.crossfader(-0.5)])
        XCTAssertEqual(automix.tick(decks: decks((true, 5), (true, 175))), [.crossfader(0)])
        XCTAssertEqual(
            automix.tick(decks: decks((true, 0), (true, 170))),
            [.crossfader(1), .pause(deck: 0)]
        )
        XCTAssertEqual(automix.phase, .playing(deck: 1))

        // And back the other way with the third track.
        XCTAssertEqual(automix.tick(decks: decks(idle, (true, 169))), [.load(tracks[2], deck: 0)])
        automix.loadFinished(track: tracks[2], deck: 0, success: true)
        XCTAssertEqual(automix.tick(decks: decks((false, 240), (true, 9))), [.play(deck: 0, matching: 1)])
        XCTAssertEqual(automix.tick(decks: decks((true, 235.5), (true, 4.5))), [.crossfader(0)])
        // The outgoing deck reaching its end also completes the crossfade.
        XCTAssertEqual(
            automix.tick(decks: decks((true, 233), (false, 0))),
            [.crossfader(-1), .pause(deck: 1)]
        )

        // Queue exhausted: the last track plays out, then automix switches off.
        XCTAssertNil(automix.upNext)
        XCTAssertEqual(automix.tick(decks: decks((true, 100), idle)), [])
        XCTAssertTrue(automix.isRunning)
        XCTAssertEqual(automix.tick(decks: decks(idle, idle)), [])
        XCTAssertFalse(automix.isRunning)
    }

    func testCarriesOnFromADeckThatIsAlreadyPlaying() {
        var automix = Automix()
        XCTAssertEqual(automix.start(queue: tracks, decks: decks(idle, (true, 120))), [])
        XCTAssertEqual(automix.phase, .playing(deck: 1))
        XCTAssertEqual(automix.tick(decks: decks(idle, (true, 120))), [.load(tracks[0], deck: 0)])
    }

    func testSkipsTracksThatFailToLoad() {
        var automix = Automix()
        _ = automix.start(queue: Array(tracks.prefix(2)), decks: decks(idle, idle))
        automix.loadFinished(track: tracks[0], deck: 0, success: false)
        XCTAssertEqual(automix.tick(decks: decks(idle, idle)), [.load(tracks[1], deck: 0)])
        automix.loadFinished(track: tracks[1], deck: 0, success: false)
        XCTAssertEqual(automix.tick(decks: decks(idle, idle)), [])
        XCTAssertFalse(automix.isRunning) // nothing could be played

        // A stale report about some other track changes nothing.
        _ = automix.start(queue: tracks, decks: decks(idle, idle))
        automix.loadFinished(track: tracks[3], deck: 0, success: true)
        XCTAssertEqual(automix.tick(decks: decks(idle, idle)), [])
        XCTAssertEqual(automix.phase, .starting(deck: 0))
    }

    func testSkipStartsAShortCrossfadeNow() {
        var automix = Automix()
        automix.settings.matchesTempo = false
        _ = automix.start(queue: tracks, decks: decks((true, 200), idle))
        automix.skip() // before the next track is ready: remembered
        XCTAssertEqual(automix.tick(decks: decks((true, 200), idle)), [.load(tracks[0], deck: 1)])
        XCTAssertEqual(automix.tick(decks: decks((true, 199), idle)), [])
        automix.loadFinished(track: tracks[0], deck: 1, success: true)

        XCTAssertEqual(automix.tick(decks: decks((true, 198), (false, 150))), [.play(deck: 1, matching: nil)])
        XCTAssertEqual(automix.tick(decks: decks((true, 196), (true, 148))), [.crossfader(0)]) // 2 s of 4
        XCTAssertEqual(
            automix.tick(decks: decks((true, 194), (true, 146))),
            [.crossfader(1), .pause(deck: 0)]
        )
    }

    func testStopAndEmptyQueue() {
        var automix = Automix()
        XCTAssertEqual(automix.start(queue: [], decks: decks(idle, idle)), [])
        XCTAssertFalse(automix.isRunning)

        _ = automix.start(queue: tracks, decks: decks(idle, idle))
        automix.stop()
        XCTAssertFalse(automix.isRunning)
        XCTAssertEqual(automix.tick(decks: decks(idle, idle)), [])
    }

    func testAPlannedMixReplacesTheFixedLength() {
        var automix = Automix()
        automix.settings.transitionSeconds = 10
        _ = automix.start(queue: Array(tracks.prefix(2)), decks: decks(idle, idle))
        automix.loadFinished(track: tracks[0], deck: 0, success: true)
        _ = automix.tick(decks: decks(idle, idle))
        XCTAssertFalse(automix.isIncomingReady)
        XCTAssertEqual(automix.tick(decks: decks((true, 200), idle)), [.load(tracks[1], deck: 1)])
        automix.loadFinished(track: tracks[1], deck: 1, success: true)
        XCTAssertTrue(automix.isIncomingReady)

        // Leave 40 s before the end, over 16 s.
        automix.plannedMix = Automix.PlannedMix(startRemaining: 40, length: 16)
        XCTAssertEqual(automix.tick(decks: decks((true, 41), idle)), [])
        XCTAssertEqual(automix.tick(decks: decks((true, 40), idle)), [.play(deck: 1, matching: 0)])
        XCTAssertEqual(automix.phase, .mixing(from: 0, to: 1))
        XCTAssertNil(automix.plannedMix)

        XCTAssertEqual(automix.tick(decks: decks((true, 32), (true, 100))), [.crossfader(0)]) // half way
        // Done with 24 s of the old track still to go.
        XCTAssertEqual(
            automix.tick(decks: decks((true, 24), (true, 92))),
            [.crossfader(1), .pause(deck: 0)]
        )
        XCTAssertEqual(automix.phase, .playing(deck: 1))
    }

    func testAHeldMixMayOutlastTheTrack() {
        var automix = Automix()
        _ = automix.start(queue: Array(tracks.prefix(2)), decks: decks(idle, idle))
        automix.loadFinished(track: tracks[0], deck: 0, success: true)
        _ = automix.tick(decks: decks(idle, idle))
        _ = automix.tick(decks: decks((true, 200), idle))
        automix.loadFinished(track: tracks[1], deck: 1, success: true)

        // The old track loops with 8 s left, for a mix of 16 s: the app
        // counts what is "left" by the clock, below zero.
        automix.plannedMix = Automix.PlannedMix(startRemaining: 8, length: 16, holds: true)
        XCTAssertEqual(automix.tick(decks: decks((true, 8), idle)), [.play(deck: 1, matching: 0)])
        XCTAssertEqual(automix.tick(decks: decks((true, 0), (true, 100))), [.crossfader(0)]) // half way
        XCTAssertEqual(automix.tick(decks: decks((true, -4), (true, 96))), [.crossfader(0.5)])
        XCTAssertEqual(
            automix.tick(decks: decks((true, -8), (true, 92))),
            [.crossfader(1), .pause(deck: 0)]
        )

        // Without the hold, the mix is cut to what is left.
        var plain = Automix()
        _ = plain.start(queue: Array(tracks.prefix(2)), decks: decks(idle, idle))
        plain.loadFinished(track: tracks[0], deck: 0, success: true)
        _ = plain.tick(decks: decks(idle, idle))
        _ = plain.tick(decks: decks((true, 200), idle))
        plain.loadFinished(track: tracks[1], deck: 1, success: true)
        plain.plannedMix = Automix.PlannedMix(startRemaining: 8, length: 16)
        _ = plain.tick(decks: decks((true, 8), idle))
        XCTAssertEqual(plain.tick(decks: decks((true, 4), (true, 100))), [.crossfader(0)])
    }
}
