import AVFoundation
import DJCore
import Observation

/// Records the master output to an AAC file in the app's Documents folder,
/// where the Files app can reach it.
@MainActor
@Observable
public final class Recorder {
    /// Folder inside Documents that holds the recordings.
    public static let folderName = "Grabaciones"

    public private(set) var isRecording = false
    public private(set) var elapsed: TimeInterval = 0
    /// The most recent finished recording.
    public private(set) var lastFileURL: URL?
    public private(set) var lastError: String?
    /// Audio lost because the device could not write fast enough.
    public private(set) var lostSeconds: TimeInterval = 0

    private let core: CoreHandle
    @ObservationIgnored private var writer: RecordingWriter?
    @ObservationIgnored private var startDate = Date()
    @ObservationIgnored private var sampleRate = 48_000.0

    init(core: CoreHandle) {
        self.core = core
    }

    public static var folderURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return documents.appendingPathComponent(folderName, isDirectory: true)
    }

    func start(sampleRate: Double) {
        guard !isRecording else { return }
        do {
            try FileManager.default.createDirectory(at: Self.folderURL, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let url = Self.folderURL.appendingPathComponent("Mezcla \(formatter.string(from: Date())).m4a")

            let writer = try RecordingWriter(core: core, url: url, sampleRate: sampleRate)
            dj_engine_set_recording(core.pointer, true)
            writer.start()
            self.writer = writer
            self.sampleRate = sampleRate
            startDate = Date()
            elapsed = 0
            lostSeconds = 0
            lastError = nil
            isRecording = true
        } catch {
            lastError = String(localized: "No se pudo iniciar la grabación: \(error.localizedDescription)")
        }
    }

    public func stop() {
        guard isRecording, let writer else { return }
        dj_engine_set_recording(core.pointer, false)
        let failure = writer.finish()
        lostSeconds = Double(dj_engine_recording_dropped_frames(core.pointer)) / sampleRate
        self.writer = nil
        isRecording = false
        lastFileURL = writer.url
        if let failure {
            lastError = String(localized: "La grabación quedó incompleta: \(failure)")
        } else if lostSeconds > 0 {
            lastError = String(localized: "La grabación perdió \(String(format: "%.1f", lostSeconds)) s de audio.")
        }
    }

    /// Called by `MixerEngine` at display rate.
    func refresh() {
        guard isRecording else { return }
        let now = Date().timeIntervalSince(startDate)
        if Int(now) != Int(elapsed) { elapsed = now }
    }
}

/// Moves recorded audio from the core's buffer into a file, on its own queue
/// so neither the audio thread nor the interface waits for the disk.
final class RecordingWriter: @unchecked Sendable {
    let url: URL

    private let core: CoreHandle
    private let file: AVAudioFile
    private let buffer: AVAudioPCMBuffer
    private let queue = DispatchQueue(label: "cabina.recording", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var interleaved: [Float]
    private var failure: String?

    private static let chunkFrames = 8_192

    init(core: CoreHandle, url: URL, sampleRate: Double) throws {
        self.core = core
        self.url = url
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 256_000,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(Self.chunkFrames)
        ), file.processingFormat.channelCount == 2, file.processingFormat.commonFormat == .pcmFormatFloat32,
            !file.processingFormat.isInterleaved
        else { throw MixerEngine.EngineError.invalidFormat }
        self.buffer = buffer
        interleaved = [Float](repeating: 0, count: 2 * Self.chunkFrames)
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in self?.drain() }
        timer.resume()
        self.timer = timer
    }

    /// Writes what is left and closes the file. Returns a description of the
    /// first write error, if there was one.
    func finish() -> String? {
        timer?.cancel()
        timer = nil
        return queue.sync {
            drain()
            return failure
        }
    }

    /// Runs on `queue`.
    private func drain() {
        guard let channels = buffer.floatChannelData else { return }
        while true {
            let count = interleaved.withUnsafeMutableBufferPointer {
                Int(dj_engine_read_recording(core.pointer, $0.baseAddress, Int32(Self.chunkFrames)))
            }
            guard count > 0 else { return }
            for frame in 0..<count {
                channels[0][frame] = interleaved[2 * frame]
                channels[1][frame] = interleaved[2 * frame + 1]
            }
            buffer.frameLength = AVAudioFrameCount(count)
            guard failure == nil else { continue } // keep emptying the core's buffer
            do {
                try file.write(from: buffer)
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
