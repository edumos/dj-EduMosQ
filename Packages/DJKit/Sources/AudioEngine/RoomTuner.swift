import AVFoundation
import Analysis
import DJCore
import Observation

/// Measures how the room and its loudspeakers colour the sound and proposes
/// a curve for the graphic equaliser: plays pink noise, listens to it with
/// the microphone and compares the octave bands.
@MainActor
@Observable
public final class RoomTuner {
    public enum State: Equatable, Sendable {
        case idle
        case measuring
        /// The curve that was applied, in dB per band.
        case done([Float])
        case failed(String)
    }

    public private(set) var state = State.idle

    private static let quietSeconds = 1.0
    private static let noiseSeconds = 4.0

    public init() {}

    /// Runs a measurement and applies the result to the mixer's equaliser.
    /// Takes about six seconds; the decks must be stopped.
    public func measure(with mixer: MixerEngine) async {
        guard state != .measuring else { return }
        guard mixer.isRunning else {
            state = .failed(String(localized: "El motor de audio está detenido."))
            return
        }
        guard !mixer.decks.contains(where: \.isPlaying), !mixer.recorder.isRecording else {
            state = .failed(String(localized: "Detén la música y la grabación antes de medir."))
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .failed(String(localized: "Sin permiso para usar el micrófono. Actívalo en Ajustes → EduMosQ."))
            return
        }

        state = .measuring
        mixer.setMeasuring(true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("medicion-sala.caf")
        defer {
            mixer.setTestNoise(false)
            mixer.setMeasuring(false)
            try? FileManager.default.removeItem(at: url)
        }

        do {
            // Let the audio route settle after opening the microphone.
            try await Task.sleep(for: .milliseconds(400))
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000.0,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            guard recorder.record() else {
                state = .failed(String(localized: "No se pudo abrir el micrófono."))
                return
            }
            // First the room by itself, then with the noise.
            try await Task.sleep(for: .seconds(Self.quietSeconds))
            mixer.setTestNoise(true)
            try await Task.sleep(for: .seconds(Self.noiseSeconds))
            recorder.stop()
            mixer.setTestNoise(false)

            guard let curve = try Self.analyse(url) else {
                state = .failed(String(localized: "El ruido de prueba casi no se oyó. Sube el volumen de los altavoces y repite."))
                return
            }
            mixer.setGraphicEQ(curve)
            mixer.setGraphicEQEnabled(true)
            state = .done(curve)
        } catch {
            state = .failed(String(localized: "La medición falló: \(error.localizedDescription)"))
        }
    }

    /// Reads the recording and compares the quiet start with the noisy rest.
    private static func analyse(_ url: URL) throws -> [Float]? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0, file.length < 2_000_000,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
        else { return nil }
        try file.read(into: buffer)
        guard let samples = buffer.floatChannelData?[0] else { return nil }
        let rate = format.sampleRate
        let count = Int(buffer.frameLength)

        // Skip the edges of each part: the noise fades in and the speakers
        // and the room take a moment to follow.
        let quietStart = Int(0.2 * rate)
        let quietEnd = Int((quietSeconds - 0.1) * rate)
        let noiseStart = Int((quietSeconds + 0.6) * rate)
        guard count > noiseStart, quietEnd > quietStart else { return nil }

        let bands = Int(DJ_GRAPHIC_EQ_BAND_COUNT)
        var floor = [Float](repeating: 0, count: bands)
        var signal = [Float](repeating: 0, count: bands)
        guard dj_measure_octave_bands(samples + quietStart, Int64(quietEnd - quietStart), rate, &floor),
              dj_measure_octave_bands(samples + noiseStart, Int64(count - noiseStart), rate, &signal)
        else { return nil }
        return RoomCorrection.curve(signal: signal.map { Double($0) }, floor: floor.map { Double($0) })
    }
}
