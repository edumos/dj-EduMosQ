import Analysis
import DJCore
import Foundation
import Observation

/// One deck and its mixer channel. Created and owned by `MixerEngine`.
///
/// Knob and fader values are stored in UI units (-1…1 or 0…1) and converted to
/// the core's units here, so views bind to them directly.
@MainActor
@Observable
public final class Deck {
    public enum TempoRange: Float, CaseIterable, Sendable {
        case narrow = 0.08
        case medium = 0.16
        case wide = 0.5

        public var label: String { "±\(Int((rawValue * 100).rounded())) %" }
    }

    public enum EQBand: Int32, Sendable {
        case low = 0, mid = 1, high = 2
    }

    public let index: Int
    public var name: String { index == 0 ? "A" : "B" }

    // Track
    public private(set) var title: String?
    public private(set) var artist: String?
    public private(set) var duration: TimeInterval = 0
    public private(set) var isLoading = false
    public private(set) var loadError: String?
    public var hasTrack: Bool { duration > 0 }

    // Analysis
    public private(set) var analysis: AnalysisResult?
    /// Full-resolution waveform, for the scrolling view.
    public private(set) var waveform: WaveformData?
    /// Coarse waveform of the whole track, for the overview.
    public private(set) var overview: WaveformData?
    /// Tempo as currently heard: the track's BPM scaled by the tempo fader.
    public var bpm: Double? { analysis?.bpm.map { $0 * Double(tempoRatio) } }

    // Transport
    public private(set) var isPlaying = false
    public private(set) var position: TimeInterval = 0
    public private(set) var cuePoint: TimeInterval = 0

    // Tempo: slider in -1…1 scaled by the selected range.
    public private(set) var tempoSlider: Float = 0
    public private(set) var tempoRange: TempoRange = .narrow
    public var tempoRatio: Float { 1 + tempoSlider * tempoRange.rawValue }
    public var tempoPercent: Float { (tempoRatio - 1) * 100 }
    /// When on, tempo changes keep the track's original pitch.
    public private(set) var keyLockEnabled = false

    // Mixer channel
    public private(set) var trimKnob: Float = 0 // -1…1 → ±12 dB
    public private(set) var eqLow: Float = 0 // -1…1 → -26…+6 dB
    public private(set) var eqMid: Float = 0
    public private(set) var eqHigh: Float = 0
    public private(set) var filterKnob: Float = 0 // -1 low-pass … +1 high-pass
    public private(set) var faderPosition: Float = 1 // 0…1

    /// Linear channel peaks with display decay applied.
    public private(set) var peakLeft: Float = 0
    public private(set) var peakRight: Float = 0

    private let core: CoreHandle
    private var deckIndex: Int32 { Int32(index) }
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var isCuePreviewing = false

    init(core: CoreHandle, index: Int) {
        self.core = core
        self.index = index
    }

    // MARK: - Loading

    public func load(url: URL) async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        loadError = nil

        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try await TrackLoader.load(url: url)
            }.value
            // A newer load started while this one was decoding: drop this result.
            guard generation == loadGeneration else {
                loaded.discard()
                return
            }
            dj_deck_load(core.pointer, deckIndex, loaded.handle)
            if let bpm = loaded.analysis.bpm {
                dj_deck_set_beatgrid(core.pointer, deckIndex, bpm, loaded.analysis.firstBeatOffset)
            }
            analysis = loaded.analysis
            waveform = loaded.waveform
            overview = loaded.waveform?.reduced(toAtMost: 1_000)
            title = loaded.title
            artist = loaded.artist
            duration = loaded.duration
            position = 0
            cuePoint = 0
            isPlaying = false
            isCuePreviewing = false
        } catch {
            guard generation == loadGeneration else { return }
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    public func unload() {
        loadGeneration += 1
        dj_deck_load(core.pointer, deckIndex, nil)
        analysis = nil
        waveform = nil
        overview = nil
        title = nil
        artist = nil
        duration = 0
        position = 0
        cuePoint = 0
        isPlaying = false
        isLoading = false
        isCuePreviewing = false
    }

    // MARK: - Transport

    public func togglePlay() {
        guard hasTrack else { return }
        isCuePreviewing = false
        setPlaying(!isPlaying)
    }

    public func seek(to seconds: TimeInterval) {
        guard hasTrack else { return }
        let target = min(max(seconds, 0), duration)
        dj_deck_seek(core.pointer, deckIndex, target)
        position = target
    }

    /// CUE pressed. While playing: return to the cue point and stop. While
    /// stopped: set the cue point here and play for as long as it is held.
    public func cuePressed() {
        guard hasTrack else { return }
        if isPlaying {
            setPlaying(false)
            seek(to: cuePoint)
        } else {
            cuePoint = dj_deck_get_position(core.pointer, deckIndex)
            isCuePreviewing = true
            setPlaying(true)
        }
    }

    public func cueReleased() {
        guard isCuePreviewing else { return }
        isCuePreviewing = false
        setPlaying(false)
        seek(to: cuePoint)
    }

    private func setPlaying(_ playing: Bool) {
        dj_deck_set_playing(core.pointer, deckIndex, playing)
        isPlaying = playing
    }

    // MARK: - Tempo

    public func setTempoSlider(_ value: Float) {
        tempoSlider = min(max(value, -1), 1)
        dj_deck_set_tempo(core.pointer, deckIndex, tempoRatio)
    }

    /// Keeps the current speed when it fits in the new range.
    public func setTempoRange(_ range: TempoRange) {
        let offset = tempoSlider * tempoRange.rawValue
        tempoRange = range
        setTempoSlider(offset / range.rawValue)
    }

    public func setKeyLock(_ enabled: Bool) {
        keyLockEnabled = enabled
        dj_deck_set_key_lock(core.pointer, deckIndex, enabled)
    }

    // MARK: - Sync

    public func canSync(to master: Deck) -> Bool {
        master !== self && analysis?.bpm != nil && master.analysis?.bpm != nil
    }

    /// Matches this deck's tempo to `master` and lines up their beats. A
    /// one-off adjustment: later tempo changes on either deck are not followed.
    public func sync(to master: Deck) {
        guard canSync(to: master), let ownBPM = analysis?.bpm, let masterBPM = master.bpm else { return }

        // Tracks an octave apart in tempo are matched at half or double time.
        var ratio = masterBPM / ownBPM
        while ratio > 1.42 { ratio /= 2 }
        while ratio < 0.71 { ratio *= 2 }
        let offset = Float(ratio - 1)

        // Keep the current fader range if it reaches; otherwise the smallest that does.
        guard let needed = TempoRange.allCases.first(where: { abs(offset) <= $0.rawValue }) else { return }
        tempoRange = abs(offset) <= tempoRange.rawValue ? tempoRange : needed
        setTempoSlider(offset / tempoRange.rawValue)

        dj_deck_sync_phase(core.pointer, deckIndex, Int32(master.index))
    }

    // MARK: - Mixer channel

    public func setTrimKnob(_ value: Float) {
        trimKnob = min(max(value, -1), 1)
        dj_deck_set_trim(core.pointer, deckIndex, pow(10, trimKnob * 12 / 20))
    }

    public func eq(_ band: EQBand) -> Float {
        switch band {
        case .low: eqLow
        case .mid: eqMid
        case .high: eqHigh
        }
    }

    public func setEQ(_ band: EQBand, _ value: Float) {
        let knob = min(max(value, -1), 1)
        switch band {
        case .low: eqLow = knob
        case .mid: eqMid = knob
        case .high: eqHigh = knob
        }
        dj_deck_set_eq(core.pointer, deckIndex, band.rawValue, knob < 0 ? knob * 26 : knob * 6)
    }

    public func setFilterKnob(_ value: Float) {
        filterKnob = min(max(value, -1), 1)
        dj_deck_set_filter(core.pointer, deckIndex, filterKnob)
    }

    public func setFaderPosition(_ value: Float) {
        faderPosition = min(max(value, 0), 1)
        // Squared taper: finer control at low volume, like an audio-taper fader.
        dj_deck_set_fader(core.pointer, deckIndex, faderPosition * faderPosition)
    }

    // MARK: - Display refresh

    /// The playhead right now, straight from the audio engine. For views that
    /// redraw every frame; `position` only updates about 30 times a second.
    public func livePosition() -> TimeInterval {
        dj_deck_get_position(core.pointer, deckIndex)
    }

    /// Pulls playhead and meters from the core. Called by `MixerEngine` at display rate.
    func refresh() {
        let playing = dj_deck_is_playing(core.pointer, deckIndex)
        if playing != isPlaying {
            // The core stopped by itself at the end of the track.
            isPlaying = playing
            isCuePreviewing = false
        }

        let current = dj_deck_get_position(core.pointer, deckIndex)
        if current != position { position = current }

        let decay: Float = 0.85
        let left = Self.meterValue(dj_deck_get_peak(core.pointer, deckIndex, 0), previous: peakLeft * decay)
        let right = Self.meterValue(dj_deck_get_peak(core.pointer, deckIndex, 1), previous: peakRight * decay)
        if left != peakLeft { peakLeft = left }
        if right != peakRight { peakRight = right }
    }

    static func meterValue(_ peak: Float, previous: Float) -> Float {
        let value = max(peak, previous)
        return value < 1e-5 ? 0 : value
    }
}
