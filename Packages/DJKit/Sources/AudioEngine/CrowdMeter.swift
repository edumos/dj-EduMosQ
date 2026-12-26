import Analysis
import AVFoundation

/// Listens to the room through the microphone and says how loud the crowd
/// is singing. It has its own small engine, apart from the one that plays
/// the music, and keeps nothing of what it hears: only a level.
public final class CrowdMeter: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var meter = VoiceBandMeter()
    private var current = 0.0
    private var hasTap = false

    public init() {}

    /// 0…1: how loud the band of the voice is right now.
    public var level: Double {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public var isRunning: Bool { engine.isRunning }

    /// Starts listening. The audio session must already allow recording.
    public func start() throws {
        stop()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "CrowdMeter", code: 1, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "No hay ningún micrófono disponible."),
            ])
        }
        let rate = format.sampleRate
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
            guard let self, let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            self.lock.lock()
            self.current = self.meter.process(samples, sampleRate: rate)
            self.lock.unlock()
        }
        hasTap = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    public func stop() {
        if hasTap {
            engine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
        engine.stop()
        lock.lock()
        meter = VoiceBandMeter()
        current = 0
        lock.unlock()
    }
}
