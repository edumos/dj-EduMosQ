import AVFoundation
@testable import AudioEngine
import XCTest

final class ClipExporterTests: XCTestCase {
    func testBestStartFindsTheLoudestStretch() {
        XCTAssertEqual(ClipPlanner.bestStart(energyPerSecond: [1, 1, 5, 6, 1, 1], window: 2), 2)
        XCTAssertEqual(ClipPlanner.bestStart(energyPerSecond: [9, 1, 1, 1], window: 2), 0)
        XCTAssertEqual(ClipPlanner.bestStart(energyPerSecond: [1, 2], window: 5), 0)
        XCTAssertEqual(ClipPlanner.bestStart(energyPerSecond: [], window: 0), 0)
    }

    func testBars() {
        XCTAssertEqual(ClipPlanner.bars(samples: [0.1, -0.5, 0.25, 0], count: 2), [1, 0.5])
        XCTAssertEqual(ClipPlanner.bars(samples: [], count: 3), [0, 0, 0])
        XCTAssertEqual(ClipPlanner.bars(samples: [0, 0], count: 2), [0, 0])
    }

    /// Writes three seconds of a tone, exports a clip from it and checks the
    /// result has picture and sound of about the right length.
    func testExportsAVideoWithSound() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("clip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let rate = 44_100.0
        let source = folder.appendingPathComponent("mezcla.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(3 * rate)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 {
            let data = try XCTUnwrap(buffer.floatChannelData?[channel])
            for index in 0..<Int(buffer.frameLength) {
                // Louder in the last two seconds.
                let gain: Float = index < Int(rate) ? 0.05 : 0.5
                data[index] = gain * Float(sin(2 * Double.pi * 440 * Double(index) / rate))
            }
        }
        do {
            let file = try AVAudioFile(forWriting: source, settings: format.settings)
            try file.write(from: buffer)
        }

        let output = folder.appendingPathComponent("clip.mp4")
        var options = ClipExporter.Options(title: "Prueba")
        options.maximumDuration = 2
        options.width = 270
        options.height = 480
        try await ClipExporter.export(audio: source, to: output, options: options)

        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.3)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1)
        XCTAssertEqual(audio.count, 1)
        let size = try await XCTUnwrap(video.first).load(.naturalSize)
        XCTAssertEqual(size.width, 270)
        XCTAssertEqual(size.height, 480)
    }

    func testPhotosTakeTurnsAndFade() {
        XCTAssertNil(ClipExporter.photo(atFrame: 10, framesPerSecond: 30, count: 0))
        // 2.5 seconds each at 30 frames per second: 75 frames per photo.
        let middle = ClipExporter.photo(atFrame: 37, framesPerSecond: 30, count: 3)
        XCTAssertEqual(middle?.index, 0)
        XCTAssertEqual(middle?.opacity ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(ClipExporter.photo(atFrame: 80, framesPerSecond: 30, count: 3)?.index, 1)
        // After the last one, the first again.
        XCTAssertEqual(ClipExporter.photo(atFrame: 75 * 3 + 30, framesPerSecond: 30, count: 3)?.index, 0)
        // At the change itself nothing shows: one has faded out, the next not yet in.
        XCTAssertEqual(ClipExporter.photo(atFrame: 75, framesPerSecond: 30, count: 3)?.opacity ?? 1, 0, accuracy: 1e-9)
    }
}
