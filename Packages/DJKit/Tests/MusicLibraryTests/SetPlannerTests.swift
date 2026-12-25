import Analysis
import MusicLibrary
import XCTest

final class SetPlannerTests: XCTestCase {
    private let c = MusicalKey(tonic: 0, isMinor: false)

    private func track(_ bpm: Double?, key: MusicalKey? = nil, energy: Double? = nil) -> SetCandidate {
        SetCandidate(id: UUID(), bpm: bpm, key: key ?? c, energy: energy)
    }

    func testTransitionCost() {
        let base = track(120)
        XCTAssertEqual(SetPlanner.transitionCost(from: base, to: track(120)), 0, accuracy: 1e-9)
        // Half time is the same tempo.
        XCTAssertEqual(SetPlanner.transitionCost(from: base, to: track(60)), 0, accuracy: 1e-9)
        let near = SetPlanner.transitionCost(from: base, to: track(123))
        let far = SetPlanner.transitionCost(from: base, to: track(132))
        XCTAssertGreaterThan(near, 0)
        XCTAssertGreaterThan(far, near)

        let g = MusicalKey(tonic: 7, isMinor: false)
        let fSharp = MusicalKey(tonic: 6, isMinor: false)
        let neighbour = SetPlanner.transitionCost(from: base, to: track(120, key: g))
        let clash = SetPlanner.transitionCost(from: base, to: track(120, key: fSharp))
        XCTAssertGreaterThan(neighbour, 0)
        XCTAssertGreaterThan(clash, neighbour)
    }

    func testKeepsTemposTogether() {
        let tracks = [100.0, 128, 101, 127, 99, 129, 102, 126].map { track($0) }
        let order = SetPlanner.order(tracks)
        XCTAssertEqual(Set(order), Set(tracks.map(\.id)))
        XCTAssertEqual(order.count, tracks.count)

        let tempos = order.map { id in tracks.first { $0.id == id }?.bpm ?? 0 }
        // The slow and the fast group each stay in one piece.
        let jumps = zip(tempos, tempos.dropFirst()).filter { abs($0 - $1) > 10 }.count
        XCTAssertEqual(jumps, 1)
        // Same input, same answer.
        XCTAssertEqual(SetPlanner.order(tracks), order)
    }

    func testEnergyRisesToAPeakAndEasesOff() {
        let energies = [0.5, 0.1, 0.9, 0.3, 0.7, 0.2, 0.8, 0.4, 0.6]
        let tracks = energies.map { track(120, energy: $0) }
        let order = SetPlanner.order(tracks)
        let played = order.map { id in tracks.first { $0.id == id }?.energy ?? 0 }
        XCTAssertEqual(played.first ?? 0, 0.1, accuracy: 1e-9)
        XCTAssertEqual(played[6], 0.9, accuracy: 1e-9) // three quarters of the way
        XCTAssertLessThan(played.last ?? 1, 0.9)
        XCTAssertGreaterThan(played.last ?? 0, played.first ?? 1)
        // Rising up to the peak.
        XCTAssertEqual(Array(played[0...6]), played[0...6].sorted())
    }

    func testFollowsOnFromWhatIsPlaying() {
        let tracks = [100.0, 128, 126, 101].map { track($0) }
        let order = SetPlanner.order(tracks, after: track(127))
        let first = tracks.first { $0.id == order[0] }?.bpm ?? 0
        XCTAssertGreaterThan(first, 120)
    }

    func testWalksTheKeyWheel() {
        let keys = [0, 6, 7, 2].map { MusicalKey(tonic: $0, isMinor: false) } // C, F♯, G, D
        let tracks = keys.map { track(120, key: $0) }
        let order = SetPlanner.order(tracks)
        let played = order.map { id in tracks.first { $0.id == id }?.key?.tonic ?? -1 }
        XCTAssertEqual(played, [0, 7, 2, 6]) // C, G, D, then the odd one out
    }

    func testSmallInputs() {
        XCTAssertEqual(SetPlanner.order([]), [])
        let one = track(120)
        XCTAssertEqual(SetPlanner.order([one]), [one.id])
        XCTAssertEqual(SetPlanner.targetEnergy(at: 0.75), 1, accuracy: 1e-9)
        XCTAssertLessThan(SetPlanner.targetEnergy(at: 0), SetPlanner.targetEnergy(at: 1))
    }
}
