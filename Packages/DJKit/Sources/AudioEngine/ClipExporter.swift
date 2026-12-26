import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// Picks which part of a recording to show and how to draw it.
enum ClipPlanner {
    /// Start, in seconds, of the `window`-second stretch with the most energy.
    static func bestStart(energyPerSecond: [Float], window: Int) -> Int {
        guard window > 0, energyPerSecond.count > window else { return 0 }
        var sum = energyPerSecond[0..<window].reduce(0, +)
        var best = sum
        var bestStart = 0
        for start in 1...(energyPerSecond.count - window) {
            sum += energyPerSecond[start + window - 1] - energyPerSecond[start - 1]
            if sum > best {
                best = sum
                bestStart = start
            }
        }
        return bestStart
    }

    /// The loudest sample of each of `count` equal slices, scaled so that the
    /// loudest slice is 1.
    static func bars(samples: [Float], count: Int) -> [Float] {
        guard count > 0, !samples.isEmpty else { return Array(repeating: 0, count: max(count, 0)) }
        var bars = [Float](repeating: 0, count: count)
        for (index, sample) in samples.enumerated() {
            let bar = min(index * count / samples.count, count - 1)
            bars[bar] = max(bars[bar], abs(sample))
        }
        let peak = bars.max() ?? 0
        return peak > 0 ? bars.map { $0 / peak } : bars
    }
}

/// Turns a recorded mix into a short vertical video for social networks:
/// the sound of its most energetic stretch over an animated waveform.
public enum ClipExporter {
    public enum ExportError: Error {
        case noAudio
        case cannotWrite(String)
    }

    public struct Options: Sendable {
        public var title: String
        /// Longest clip, in seconds.
        public var maximumDuration: TimeInterval = 60
        public var width = 1080
        public var height = 1920
        public var framesPerSecond = 30
        /// Pictures of the night to show behind the waveform, one after
        /// another. Files that cannot be read are skipped.
        public var photos: [URL] = []
        public static let maximumPhotos = 24
        public static let secondsPerPhoto = 2.5

        public init(title: String) {
            self.title = title
        }
    }

    private struct Scene {
        var title: String
        var bars: [Float]
        /// Loudness of each video frame, 0…1.
        var levels: [Float]
        var photos: [CGImage] = []
    }

    /// Which photo is on screen at a frame, and how visible it is: each
    /// fades in and out so the change is not a cut.
    static func photo(atFrame frame: Int, framesPerSecond: Int, count: Int) -> (index: Int, opacity: Double)? {
        guard count > 0, framesPerSecond > 0 else { return nil }
        let each = Options.secondsPerPhoto
        let seconds = Double(frame) / Double(framesPerSecond)
        let within = seconds.truncatingRemainder(dividingBy: each)
        let edge = min(within, each - within)
        return (Int(seconds / each) % count, min(edge / 0.3, 1))
    }

    private static func loadPhotos(_ urls: [URL], longestSide: Int) -> [CGImage] {
        urls.prefix(Options.maximumPhotos).compactMap { url in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longestSide,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }

    /// Writes an MP4 to `output`, replacing any file there. `progress` gets
    /// values from 0 to 1 from a background thread.
    public static func export(
        audio: URL, to output: URL, options: Options, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        // Find the stretch to show.
        let file = try AVAudioFile(forReading: audio)
        let rate = file.processingFormat.sampleRate
        guard file.length > 0, rate > 0 else { throw ExportError.noAudio }
        let total = Double(file.length) / rate
        let duration = min(options.maximumDuration, total)
        let energy = try energyPerSecond(of: file)
        let start = Double(ClipPlanner.bestStart(energyPerSecond: energy, window: Int(duration.rounded(.down))))
        let range = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 44_100),
            duration: CMTime(seconds: duration, preferredTimescale: 44_100)
        )

        let mono = try monoSamples(of: file, from: start, seconds: duration)
        let frameCount = max(Int(duration * Double(options.framesPerSecond)), 1)
        var levels = [Float](repeating: 0, count: frameCount)
        let perFrame = max(mono.count / frameCount, 1)
        for frame in 0..<frameCount {
            let slice = mono[min(frame * perFrame, mono.count)..<min((frame + 1) * perFrame, mono.count)]
            levels[frame] = slice.reduce(0) { max($0, abs($1)) }
        }
        var scene = Scene(title: options.title, bars: ClipPlanner.bars(samples: mono, count: 48), levels: levels)
        scene.photos = loadPhotos(options.photos, longestSide: max(options.width, options.height))

        // Reader: the audio of that stretch, decoded.
        let asset = AVURLAsset(url: audio)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw ExportError.noAudio }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(readerOutput)

        // Writer: H.264 video and AAC audio.
        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: options.width,
            AVVideoHeightKey: options.height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: options.width,
                kCVPixelBufferHeightKey as String: options.height,
            ]
        )
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ])
        videoInput.expectsMediaDataInRealTime = false
        audioInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)
        writer.add(audioInput)

        guard reader.startReading() else {
            throw ExportError.cannotWrite(reader.error?.localizedDescription ?? "lectura")
        }
        guard writer.startWriting() else {
            throw ExportError.cannotWrite(writer.error?.localizedDescription ?? "escritura")
        }
        writer.startSession(atSourceTime: range.start)

        // The writer interleaves the two tracks: feed whichever asks for data.
        var frame = 0
        var videoDone = false
        var audioDone = false
        while !(videoDone && audioDone) {
            try Task.checkCancellation()
            guard writer.status == .writing else {
                throw ExportError.cannotWrite(writer.error?.localizedDescription ?? "escritura")
            }
            var advanced = false
            if !videoDone, videoInput.isReadyForMoreMediaData {
                advanced = true
                if frame < frameCount, let pool = adaptor.pixelBufferPool {
                    let buffer = try draw(scene, frame: frame, of: frameCount, pool: pool, options: options)
                    let time = range.start + CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(options.framesPerSecond))
                    guard adaptor.append(buffer, withPresentationTime: time) else {
                        throw ExportError.cannotWrite(writer.error?.localizedDescription ?? "vídeo")
                    }
                    frame += 1
                    if frame % 15 == 0 { progress(Double(frame) / Double(frameCount)) }
                } else {
                    videoInput.markAsFinished()
                    videoDone = true
                }
            }
            if !audioDone, audioInput.isReadyForMoreMediaData {
                advanced = true
                if let sample = readerOutput.copyNextSampleBuffer() {
                    guard audioInput.append(sample) else {
                        throw ExportError.cannotWrite(writer.error?.localizedDescription ?? "audio")
                    }
                } else {
                    audioInput.markAsFinished()
                    audioDone = true
                }
            }
            if !advanced { try await Task.sleep(for: .milliseconds(5)) }
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw ExportError.cannotWrite(writer.error?.localizedDescription ?? "cierre")
        }
        progress(1)
    }

    // MARK: - Audio

    private static func energyPerSecond(of file: AVAudioFile) throws -> [Float] {
        let format = file.processingFormat
        let chunk = AVAudioFrameCount(format.sampleRate.rounded())
        guard chunk > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return [] }
        var energy: [Float] = []
        file.framePosition = 0
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData?[0] else { break }
            var sum: Float = 0
            for index in 0..<Int(buffer.frameLength) { sum += data[index] * data[index] }
            energy.append(sum)
        }
        return energy
    }

    private static func monoSamples(of file: AVAudioFile, from start: TimeInterval, seconds: TimeInterval) throws -> [Float] {
        let format = file.processingFormat
        let first = AVAudioFramePosition(start * format.sampleRate)
        let wanted = min(AVAudioFramePosition(seconds * format.sampleRate), file.length - first)
        guard wanted > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(wanted))
        else { return [] }
        file.framePosition = first
        try file.read(into: buffer, frameCount: AVAudioFrameCount(wanted))
        guard let data = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }

    // MARK: - Drawing

    private static func draw(
        _ scene: Scene, frame: Int, of frameCount: Int, pool: CVPixelBufferPool, options: Options
    ) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created)
        guard let buffer = created else { throw ExportError.cannotWrite("memoria de vídeo") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: CVPixelBufferGetWidth(buffer),
            height: CVPixelBufferGetHeight(buffer),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { throw ExportError.cannotWrite("lienzo de vídeo") }

        let width = Double(options.width), height = Double(options.height)
        let played = Double(frame) / Double(max(frameCount - 1, 1))
        let level = Double(scene.levels[min(frame, scene.levels.count - 1)])

        context.setFillColor(red: 0.04, green: 0.04, blue: 0.07, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // A photo of the night fills the picture, darkened so that what is
        // drawn over it can still be read.
        if let shown = photo(atFrame: frame, framesPerSecond: options.framesPerSecond, count: scene.photos.count) {
            let image = scene.photos[shown.index]
            let scale = max(width / Double(image.width), height / Double(image.height))
            let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
            context.saveGState()
            context.setAlpha(0.75 * shown.opacity)
            context.draw(image, in: CGRect(
                x: (width - size.width) / 2, y: (height - size.height) / 2, width: size.width, height: size.height
            ))
            context.restoreGState()
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 0.25)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }

        // A disc that breathes with the music.
        let radius = width * (0.22 + 0.10 * level)
        context.setFillColor(red: 1.0, green: 0.45, blue: 0.1, alpha: 0.18 + 0.25 * level)
        context.fillEllipse(in: CGRect(
            x: width / 2 - radius, y: height * 0.68 - radius, width: 2 * radius, height: 2 * radius
        ))

        // Waveform bars: orange once played, grey before.
        let margin = width * 0.08
        let slot = (width - 2 * margin) / Double(max(scene.bars.count, 1))
        let middle = height * 0.36
        for (index, bar) in scene.bars.enumerated() {
            let isPlayed = (Double(index) + 0.5) / Double(scene.bars.count) <= played
            if isPlayed {
                context.setFillColor(red: 1.0, green: 0.5, blue: 0.15, alpha: 1)
            } else {
                context.setFillColor(red: 0.45, green: 0.47, blue: 0.55, alpha: 1)
            }
            let barHeight = max(Double(bar) * height * 0.22, 6)
            context.fill(CGRect(
                x: margin + Double(index) * slot + slot * 0.15, y: middle - barHeight / 2,
                width: slot * 0.7, height: barHeight
            ))
        }

        drawText(scene.title, in: context, centreX: width / 2, baseline: height * 0.86, size: width * 0.06, maxWidth: width * 0.84)
        return buffer
    }

    private static func drawText(
        _ text: String, in context: CGContext, centreX: Double, baseline: Double, size: Double, maxWidth: Double
    ) {
        guard !text.isEmpty else { return }
        var fontSize = size
        var line = makeLine(text, size: fontSize)
        var lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        if lineWidth > maxWidth, lineWidth > 0 {
            fontSize *= maxWidth / lineWidth
            line = makeLine(text, size: fontSize)
            lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.textPosition = CGPoint(x: centreX - lineWidth / 2, y: baseline)
        CTLineDraw(line, context)
    }

    private static func makeLine(_ text: String, size: Double) -> CTLine {
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }
}
