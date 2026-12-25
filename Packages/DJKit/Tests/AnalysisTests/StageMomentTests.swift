import Analysis
import XCTest

final class StageMomentTests: XCTestCase {
    /// 120 BPM: intro to beat 32, full energy to 96, breakdown to 128, full
    /// energy to 192, outro to 224.
    private let structure = TrackStructure(
        beatInterval: 0.5, firstBeat: 0, totalBeats: 224, phraseOffset: 0,
        sections: [
            .init(kind: .intro, startBeat: 0, beats: 32),
            .init(kind: .peak, startBeat: 32, beats: 64),
            .init(kind: .breakdown, startBeat: 96, beats: 32),
            .init(kind: .peak, startBeat: 128, beats: 64),
            .init(kind: .outro, startBeat: 192, beats: 32),
        ],
        energy: 0.6, introBeats: 32, outroStartBeat: 192
    )

    func testCountsDownToTheDrop() {
        let moment = StageMoment.at(position: 14, structure: structure) // beat 28
        XCTAssertTrue(moment.hasBeat)
        XCTAssertEqual(moment.section, .intro)
        XCTAssertEqual(moment.beatsToDrop ?? -1, 4, accuracy: 1e-9)
        XCTAssertNil(moment.beatsSinceDrop)
        XCTAssertEqual(moment.beatInBar, 0)
        XCTAssertEqual(moment.beatPhase, 0, accuracy: 1e-9)
        XCTAssertEqual(moment.phraseIndex, 1)
    }

    func testKnowsWhenTheDropHasJustLanded() {
        let moment = StageMoment.at(position: 16.25, structure: structure) // beat 32.5
        XCTAssertEqual(moment.section, .peak)
        XCTAssertNil(moment.beatsToDrop)
        XCTAssertEqual(moment.beatsSinceDrop ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(moment.beatPhase, 0.5, accuracy: 1e-9)
        XCTAssertEqual(moment.phraseIndex, 2)
    }

    func testBreakdownLeadsToTheSecondDrop() {
        let moment = StageMoment.at(position: 60, structure: structure) // beat 120
        XCTAssertEqual(moment.section, .breakdown)
        XCTAssertEqual(moment.beatsToDrop ?? -1, 8, accuracy: 1e-9)
        XCTAssertEqual(moment.phraseIndex, 7)
    }

    func testNoDropLeftInTheOutro() {
        let moment = StageMoment.at(position: 100, structure: structure) // beat 200
        XCTAssertEqual(moment.section, .outro)
        XCTAssertNil(moment.beatsToDrop)
        XCTAssertNil(moment.beatsSinceDrop)
    }

    func testPhraseGridThatStartsLate() {
        var shifted = structure
        shifted.phraseOffset = 4
        let moment = StageMoment.at(position: 3, structure: shifted) // track beat 6, grid beat 2
        XCTAssertEqual(moment.beat, 2, accuracy: 1e-9)
        XCTAssertEqual(moment.beatInBar, 2)
        // Before the grid starts the bar position still makes sense.
        let early = StageMoment.at(position: 0.5, structure: shifted) // grid beat -3
        XCTAssertEqual(early.beatInBar, 1)
        XCTAssertEqual(early.phraseIndex, 0)
    }

    func testWithoutABeatGrid() {
        let moment = StageMoment.at(position: 10, structure: nil)
        XCTAssertFalse(moment.hasBeat)
        XCTAssertNil(moment.beatsToDrop)
        XCTAssertEqual(moment, StageMoment())
    }
}
