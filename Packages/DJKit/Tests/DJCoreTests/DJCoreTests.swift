import DJCore
import XCTest

final class DJCoreTests: XCTestCase {
    private let sampleRate = 48_000.0
    private var engine: OpaquePointer!

    override func setUp() {
        engine = dj_engine_create(sampleRate)
    }

    override func tearDown() {
        dj_engine_destroy(engine)
    }

    /// Renders `seconds` of audio in 256-frame blocks and returns the peak of the last block.
    @discardableResult
    private func render(seconds: Double) -> Float {
        let frames = 256
        var left = [Float](repeating: 1, count: frames)
        var right = [Float](repeating: 1, count: frames)
        let blocks = max(1, Int(seconds * sampleRate) / frames)
        for _ in 0..<blocks {
            dj_engine_render(engine, &left, &right, Int32(frames))
        }
        XCTAssertEqual(left, right)
        return left.map(abs).max() ?? 0
    }

    func testSilentByDefault() {
        XCTAssertEqual(render(seconds: 0.1), 0)
        XCTAssertEqual(dj_engine_get_peak(engine, 0), 0)
    }

    func testToneReachesExpectedLevel() {
        dj_engine_set_test_tone(engine, true, 1_000)
        XCTAssertEqual(render(seconds: 0.5), 0.25, accuracy: 0.005)
    }

    func testToneFadesOutWithoutHardStop() {
        dj_engine_set_test_tone(engine, true, 1_000)
        render(seconds: 0.5)
        dj_engine_set_test_tone(engine, false, 1_000)
        XCTAssertLessThan(render(seconds: 0.5), 0.0001)
    }

    func testMasterGainScalesOutput() {
        dj_engine_set_test_tone(engine, true, 1_000)
        dj_engine_set_master_gain(engine, 0.5)
        XCTAssertEqual(render(seconds: 0.5), 0.125, accuracy: 0.005)
    }

    func testMasterGainIsClamped() {
        dj_engine_set_master_gain(engine, 10)
        XCTAssertEqual(dj_engine_get_master_gain(engine), 2)
        dj_engine_set_master_gain(engine, -1)
        XCTAssertEqual(dj_engine_get_master_gain(engine), 0)
    }

    // The core's behaviour is covered in depth by CoreTests/core_tests.cpp.
    // These two check that the deck API works when called from Swift.

    private func loadSine(deck: Int32, seconds: Double) {
        let rate = 44_100.0
        let frames = Int(seconds * rate)
        let track = dj_track_create(Int64(frames), rate)!
        let left = dj_track_channel(track, 0)!
        let right = dj_track_channel(track, 1)!
        for i in 0..<frames {
            let sample = Float(0.5 * sin(2 * Double.pi * 1_000 * Double(i) / rate))
            left[i] = sample
            right[i] = sample
        }
        dj_deck_load(engine, deck, track)
    }

    func testDeckPlaysLoadedTrack() {
        loadSine(deck: 0, seconds: 2)
        dj_engine_set_crossfader(engine, -1)
        XCTAssertEqual(dj_deck_get_duration(engine, 0), 2, accuracy: 0.001)
        XCTAssertEqual(render(seconds: 0.2), 0)

        dj_deck_set_playing(engine, 0, true)
        XCTAssertEqual(render(seconds: 0.5), 0.5, accuracy: 0.01)
        XCTAssertEqual(dj_deck_get_position(engine, 0), 0.5, accuracy: 0.01)
    }

    func testDeckStopsAtEndOfTrack() {
        loadSine(deck: 1, seconds: 0.25)
        dj_deck_set_playing(engine, 1, true)
        render(seconds: 0.5)
        XCTAssertFalse(dj_deck_is_playing(engine, 1))
        XCTAssertEqual(dj_deck_get_position(engine, 1), 0.25, accuracy: 0.001)
    }

    func testLoopKeepsPlayheadInside() {
        loadSine(deck: 0, seconds: 4)
        dj_deck_set_playing(engine, 0, true)
        dj_deck_set_loop(engine, 0, 0.5, 1.0)
        render(seconds: 2.2)
        let position = dj_deck_get_position(engine, 0)
        XCTAssertTrue(position >= 0.5 && position < 1.0, "position \(position)")
        dj_deck_clear_loop(engine, 0)
        render(seconds: 1.0)
        XCTAssertGreaterThan(dj_deck_get_position(engine, 0), 1.0)
    }

    func testEffectConstantsMatchTheCore() {
        // Deck.Effect in AudioEngine relies on these raw values.
        XCTAssertEqual(Int(DJ_FX_ECHO), 1)
        XCTAssertEqual(Int(DJ_FX_CRUSH), 6)
    }

    func testSamplerPlaysBuiltInSound() {
        XCTAssertNil(dj_sample_create_builtin(DJ_BUILTIN_SAMPLE_COUNT))
        dj_sampler_load(engine, 0, dj_sample_create_builtin(0))
        dj_sampler_trigger(engine, 0)
        XCTAssertTrue(dj_sampler_is_playing(engine, 0))
        XCTAssertGreaterThan(render(seconds: 0.05), 0.2)
        render(seconds: 1.0)
        XCTAssertFalse(dj_sampler_is_playing(engine, 0))
    }

    func testGraphicEqualiserBands() {
        XCTAssertEqual(Int(DJ_GRAPHIC_EQ_BAND_COUNT), 10)
        XCTAssertEqual(dj_graphic_eq_frequency(0), 31.25, accuracy: 1e-9)
        XCTAssertEqual(dj_graphic_eq_frequency(9), 16_000, accuracy: 1e-9)
        XCTAssertEqual(dj_graphic_eq_frequency(10), 0)
        dj_engine_set_graphic_eq_band(engine, 5, 12)
        dj_engine_set_graphic_eq_band(engine, 99, 12)
        dj_engine_set_graphic_eq_enabled(engine, false)
        render(seconds: 0.1)
    }

    func testPeakResetsAfterRead() {
        dj_engine_set_test_tone(engine, true, 1_000)
        render(seconds: 0.5)
        XCTAssertEqual(dj_engine_get_peak(engine, 0), 0.25, accuracy: 0.005)
        XCTAssertEqual(dj_engine_get_peak(engine, 0), 0)
        XCTAssertEqual(dj_engine_get_peak(engine, 1), 0.25, accuracy: 0.005)
        XCTAssertEqual(dj_engine_get_peak(engine, 7), 0)
    }
}
