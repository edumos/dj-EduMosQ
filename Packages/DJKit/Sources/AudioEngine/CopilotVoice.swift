import AVFoundation
import DJCore
import Foundation

/// Speaks short announcements to the DJ. The speech is synthesised to memory
/// and played by the core into the headphone mix only, so the audience and
/// the recording never hear it.
@MainActor
public final class CopilotVoice {
    private let core: CoreHandle
    private let synthesizer = AVSpeechSynthesizer()
    /// Counts requests, so that speech that arrives late does not cut off a
    /// newer announcement.
    private var generation = 0
    /// Announcements longer than this are dropped rather than played.
    private static let longestSeconds = 15.0

    init(core: CoreHandle) {
        self.core = core
    }

    /// The language the app is showing, with the device's region when it is
    /// the same language: announcements are written in it.
    public nonisolated static var appLanguage: String {
        let app = String((Bundle.main.preferredLocalizations.first ?? "es").prefix(2))
        let device = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        if device.hasPrefix(app + "-") { return device }
        return app == "en" ? "en-US" : app == "es" ? "es-ES" : app
    }

    public var isSpeaking: Bool { dj_voice_is_playing(core.pointer) }

    public func stop() {
        generation += 1
        dj_voice_stop(core.pointer)
    }

    /// Says `text`, replacing whatever is being said.
    public func speak(_ text: String, language: String = CopilotVoice.appLanguage) {
        generation += 1
        let request = generation
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
            ?? AVSpeechSynthesisVoice(language: String(language.prefix(2)))
        // A little faster than the default: announcements must be short.
        utterance.rate = min(AVSpeechUtteranceDefaultSpeechRate * 1.1, AVSpeechUtteranceMaximumSpeechRate)

        let collector = SpeechCollector()
        synthesizer.write(utterance) { [weak self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            // An empty buffer marks the end of the speech.
            guard pcm.frameLength > 0 else {
                let speech = collector.take()
                Task { @MainActor in self?.play(speech, request: request) }
                return
            }
            collector.append(pcm)
        }
    }

    private func play(_ speech: SpeechCollector.Speech, request: Int) {
        guard request == generation, speech.rate > 0, !speech.samples.isEmpty,
              Double(speech.samples.count) / speech.rate <= Self.longestSeconds,
              let track = dj_track_create(Int64(speech.samples.count), speech.rate)
        else { return }
        for channel in 0..<2 {
            guard let target = dj_track_channel(track, Int32(channel)) else { continue }
            speech.samples.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return }
                target.update(from: base, count: source.count)
            }
        }
        dj_voice_play(core.pointer, track)
    }
}

/// Gathers the pieces of synthesised speech, which arrive on another thread.
private final class SpeechCollector: @unchecked Sendable {
    struct Speech: Sendable {
        var samples: [Float] = []
        var rate: Double = 0
    }

    private let lock = NSLock()
    private var speech = Speech()

    func append(_ buffer: AVAudioPCMBuffer) {
        let count = Int(buffer.frameLength)
        var samples = [Float](repeating: 0, count: count)
        if let data = buffer.floatChannelData {
            for index in 0..<count { samples[index] = data[0][index] }
        } else if let data = buffer.int16ChannelData {
            for index in 0..<count { samples[index] = Float(data[0][index]) / 32_768 }
        } else if let data = buffer.int32ChannelData {
            for index in 0..<count { samples[index] = Float(data[0][index]) / 2_147_483_648 }
        } else {
            return
        }
        lock.lock()
        speech.samples.append(contentsOf: samples)
        speech.rate = buffer.format.sampleRate
        lock.unlock()
    }

    func take() -> Speech {
        lock.lock()
        defer { lock.unlock() }
        let result = speech
        speech = Speech()
        return result
    }
}
