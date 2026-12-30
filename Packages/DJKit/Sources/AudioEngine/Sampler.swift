import DJCore
import Foundation
import Observation

/// Eight pads that play short sounds over the mix. They start with built-in
/// synthesised sounds; any pad can be given an audio file instead.
@MainActor
@Observable
public final class Sampler {
    public struct Pad: Identifiable, Sendable {
        public let id: Int
        public var name: String?
        public var isPlaying = false
        public var isLoading = false
        /// False once the pad holds a file chosen by the user.
        public var isBuiltIn = true
    }

    public private(set) var pads: [Pad] = (0..<Int(DJ_SAMPLER_SLOT_COUNT)).map { Pad(id: $0) }
    /// Volume knob position, 0…1.
    public private(set) var volume: Float = 0.8
    public private(set) var loadError: String?

    private static let builtInNames = [
        String(localized: "Bombo"), String(localized: "Caja"), String(localized: "Palmas"), "Hi-hat",
        String(localized: "Bocina"), String(localized: "Sirena"), String(localized: "Láser"), String(localized: "Subida"),
    ]

    private let core: CoreHandle
    @ObservationIgnored private var loadGenerations = Array(repeating: 0, count: Int(DJ_SAMPLER_SLOT_COUNT))

    init(core: CoreHandle) {
        self.core = core
        for pad in pads.indices { restoreBuiltIn(pad) }
        setVolume(volume)
    }

    public func trigger(_ pad: Int) {
        guard pads.indices.contains(pad), pads[pad].name != nil else { return }
        dj_sampler_trigger(core.pointer, Int32(pad))
        pads[pad].isPlaying = true
    }

    public func stop(_ pad: Int) {
        guard pads.indices.contains(pad) else { return }
        dj_sampler_stop(core.pointer, Int32(pad))
    }

    public func stopAll() {
        for pad in pads.indices { stop(pad) }
    }

    public func setVolume(_ value: Float) {
        volume = min(max(value, 0), 1)
        // Squared taper, as on the channel faders.
        dj_sampler_set_gain(core.pointer, volume * volume)
    }

    /// Replaces a pad's sound with an audio file of up to a minute.
    public func load(url: URL, into pad: Int) async {
        guard pads.indices.contains(pad) else { return }
        loadGenerations[pad] += 1
        let generation = loadGenerations[pad]
        pads[pad].isLoading = true
        loadError = nil

        do {
            let sample = try await Task.detached(priority: .userInitiated) {
                try TrackLoader.loadSample(url: url)
            }.value
            guard generation == loadGenerations[pad] else {
                dj_track_destroy(sample.handle)
                return
            }
            dj_sampler_load(core.pointer, Int32(pad), sample.handle)
            pads[pad].name = sample.name
            pads[pad].isBuiltIn = false
            pads[pad].isPlaying = false
        } catch {
            guard generation == loadGenerations[pad] else { return }
            loadError = error.localizedDescription
        }
        pads[pad].isLoading = false
    }

    /// A sound made by the app to dress a transition.
    public enum TransitionSound: Int32, Sendable {
        case riser = 0, impact, downlifter, swell
    }

    /// Plays a transition sound `seconds` long over the mix, at the sampler's
    /// volume, without using a pad. `voice` 0 or 1: a sound replaces the one
    /// sounding on its voice.
    public func playTransition(_ sound: TransitionSound, seconds: Double, voice: Int = 0) {
        guard let made = dj_sample_create_transition(sound.rawValue, seconds) else { return }
        dj_transition_play(core.pointer, Int32(voice), made, 0.7 * volume * volume)
    }

    public func stopTransitions() {
        dj_transition_stop(core.pointer)
    }

    /// Puts the built-in sound back on a pad.
    public func restoreBuiltIn(_ pad: Int) {
        guard pads.indices.contains(pad) else { return }
        loadGenerations[pad] += 1
        let sample = pad < Int(DJ_BUILTIN_SAMPLE_COUNT) ? dj_sample_create_builtin(Int32(pad)) : nil
        dj_sampler_load(core.pointer, Int32(pad), sample)
        pads[pad].name = sample != nil && pad < Self.builtInNames.count ? Self.builtInNames[pad] : nil
        pads[pad].isBuiltIn = true
        pads[pad].isPlaying = false
        pads[pad].isLoading = false
    }

    /// Pulls the playing flags from the core. Called by `MixerEngine` at display rate.
    func refresh() {
        for pad in pads.indices {
            let playing = dj_sampler_is_playing(core.pointer, Int32(pad))
            if playing != pads[pad].isPlaying { pads[pad].isPlaying = playing }
        }
    }
}
