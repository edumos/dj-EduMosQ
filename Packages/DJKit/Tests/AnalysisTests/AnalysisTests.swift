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
}
