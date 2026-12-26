import MusicLibrary
import XCTest

final class SilenceGuardTests: XCTestCase {
    private typealias Deck = SilenceGuard.DeckState
    private let empty = SilenceGuard.DeckState(isPlaying: false, hasTrack: false, remaining: 0)

    func testFineWhileThereIsMusicLeft() {
        let decks = [Deck(isPlaying: true, hasTrack: true, remaining: 120), empty]
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .fine)
    }

    func testWarnsThenAsksForRescue() {
        var decks = [Deck(isPlaying: true, hasTrack: true, remaining: 25), empty]
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .endingSoon(deck: 0, seconds: 25))
        decks[0].remaining = 8
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .rescue(deck: 0))
    }

    func testTheDeckWithMoreMusicCounts() {
        // Deck A is ending, but B is already playing with plenty left.
        var decks = [
            Deck(isPlaying: true, hasTrack: true, remaining: 5),
            Deck(isPlaying: true, hasTrack: true, remaining: 200),
        ]
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .fine)
        // Both ending: the later one is the last music there is.
        decks[1].remaining = 20
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .endingSoon(deck: 1, seconds: 20))
    }

    func testALoopNeverEnds() {
        let decks = [Deck(isPlaying: true, hasTrack: true, remaining: .infinity), empty]
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .fine)
    }

    func testATrackThatRanOutIsSilence() {
        let decks = [empty, Deck(isPlaying: false, hasTrack: true, remaining: 0)]
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .silent(deck: 1))
    }

    func testAPauseByTheDJIsNotSilence() {
        let decks = [Deck(isPlaying: false, hasTrack: true, remaining: 90), empty]
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .fine)
        XCTAssertEqual(SilenceGuard.verdict(decks: [empty, empty]), .fine)
    }

    func testAWaitingDeckDoesNotHideTheEnd() {
        // B is loaded but stopped: A is still the last music playing.
        let decks = [
            Deck(isPlaying: true, hasTrack: true, remaining: 9),
            Deck(isPlaying: false, hasTrack: true, remaining: 180),
        ]
        XCTAssertEqual(SilenceGuard.verdict(decks: decks), .rescue(deck: 0))
    }
}
