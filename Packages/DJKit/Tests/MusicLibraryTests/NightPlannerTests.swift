import Analysis
import MusicLibrary
import XCTest

final class NightPlannerTests: XCTestCase {
    /// Twenty tracks of four minutes, from calm (0) to intense (1).
    private func library() -> [NightPlanner.Candidate] {
        (0..<20).map { index in
            NightPlanner.Candidate(
                track: SetCandidate(
                    id: UUID(), bpm: 100 + Double(index), key: MusicalKey(tonic: 0, isMinor: false),
                    energy: Double(index) / 19
                ),
                duration: 240
            )
        }
    }

    func testEachBlockGetsMusicOfItsIntensityAndLength() {
        let tracks = library()
        let energy = Dictionary(uniqueKeysWithValues: tracks.map { ($0.track.id, $0.track.energy ?? 0) })
        let blocks = [
            NightBlock(name: "Cena", minutes: 20, energy: 0.1),
            NightBlock(name: "Baile", minutes: 20, energy: 0.95),
        ]
        let plan = NightPlanner.plan(blocks: blocks, tracks: tracks)
        XCTAssertEqual(plan.count, 2)
        // Twenty minutes of four-minute tracks, less what the mixes take.
        XCTAssertEqual(plan[0].count, 6)
        XCTAssertEqual(plan[1].count, 6)
        XCTAssertGreaterThanOrEqual(NightPlanner.length(of: plan[0], tracks: tracks), 20 * 60)

        let calm = plan[0].compactMap { energy[$0] }
        let intense = plan[1].compactMap { energy[$0] }
        XCTAssertLessThan(calm.max() ?? 1, intense.min() ?? 0)
    }

    func testNoTrackIsUsedTwiceAndAShortLibraryLeavesBlocksShort() {
        let tracks = Array(library().prefix(5))
        let blocks = [
            NightBlock(name: "Uno", minutes: 60, energy: 0.5),
            NightBlock(name: "Dos", minutes: 60, energy: 0.9),
        ]
        let plan = NightPlanner.plan(blocks: blocks, tracks: tracks)
        let all = plan.flatMap { $0 }
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(Set(all).count, 5)
        // The block that asks for the extreme chose first and took them all.
        XCTAssertEqual(plan[1].count, 5)
        XCTAssertTrue(plan[0].isEmpty)
    }

    func testEmptyInputs() {
        XCTAssertEqual(NightPlanner.plan(blocks: [], tracks: library()), [])
        let block = NightBlock(name: "Baile", minutes: 30, energy: 0.8)
        XCTAssertEqual(NightPlanner.plan(blocks: [block], tracks: []), [[]])
    }

    func testTheSamePlanEveryTime() {
        let tracks = library()
        let blocks = [NightBlock(name: "Baile", minutes: 30, energy: 0.8)]
        XCTAssertEqual(
            NightPlanner.plan(blocks: blocks, tracks: tracks),
            NightPlanner.plan(blocks: blocks, tracks: tracks.reversed())
        )
    }
}
