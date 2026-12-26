import XCTest
@testable import AudioEngine

#if canImport(CoreML)
import CoreML

/// The network converted for Core ML must answer what the one published by
/// Deezer does. The figures below come from running the published network,
/// in TensorFlow, on the same made-up spectrogram.
final class StemModelTests: XCTestCase {
    private func packageURL() -> URL {
        // …/Packages/DJKit/Tests/AudioEngineTests/StemModelTests.swift → the repository
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("App/Models/StemSeparator.mlpackage")
    }

    func testTheConvertedNetworkAnswersLikeThePublishedOne() async throws {
        let package = packageURL()
        try XCTSkipUnless(FileManager.default.fileExists(atPath: package.path), "the model is not in the repository")
        let compiled = try await MLModel.compileModel(at: package)
        addTeardownBlock { try? FileManager.default.removeItem(at: compiled) }
        let model = try StemModel(compiledAt: compiled)

        let frames = StemModel.frames, bins = StemModel.bins
        var mix = [Float](repeating: 0, count: frames * bins * 2)
        for t in 0..<frames {
            for f in 0..<bins {
                for c in 0..<2 {
                    let wave = 1 + sin(0.37 * Double(t) + 0.11 * Double(f) + Double(c))
                    mix[(t * bins + f) * 2 + c] = Float(wave * 20 / (1 + Double(f) / 40))
                }
            }
        }
        var estimates = [Float](repeating: -1, count: frames * bins * 8)
        XCTAssertTrue(model.estimate(mix: mix, estimates: &estimates))

        var sums = [Double](repeating: 0, count: 4)
        for index in estimates.indices { sums[(index % 8) / 2] += Double(estimates[index]) }
        // Shown in the run's notes, to compare by eye.
        print("::notice::stem model sums \(sums.map { Int($0) }) values \(estimates[(256 * bins + 20) * 8 + 2]) \(estimates[(511 * bins + 1023) * 8 + 7]) \(estimates[(10 * bins + 5) * 8])")
        // vocals, drums, bass, other, as the published network gives them.
        // The converted one works in half precision: a few per cent apart is
        // what that costs, and the parts are told apart by ratios of these.
        let expected = [1_187_653.25, 209_601.98, 1_048.96, 1_271_514.5]
        for part in [0, 1, 3] {
            XCTAssertEqual(sums[part], expected[part], accuracy: expected[part] * 0.08, "part \(part)")
        }
        XCTAssertEqual(sums[2], expected[2], accuracy: 600, "bass")
        // And a few single values, spread over the answer.
        func value(_ t: Int, _ f: Int, _ c: Int) -> Double { Double(estimates[(t * bins + f) * 8 + c]) }
        XCTAssertEqual(value(256, 20, 2), 3.3463, accuracy: 0.4)
        XCTAssertEqual(value(511, 1023, 7), 0.9605, accuracy: 0.1)
        XCTAssertEqual(value(10, 5, 0), 0.1676, accuracy: 0.03)
    }
}
#endif
