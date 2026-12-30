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

    public enum Effect: Int32, CaseIterable, Sendable {
        case echo = 1, reverb, flanger, phaser, gate, crush

        public var label: String {
            switch self {
            case .echo: "Eco"
            case .reverb: "Reverb"
            case .flanger: "Flanger"
            case .phaser: "Phaser"
            case .gate: "Gate"
            case .crush: "Crusher"
            }
        }

        /// Whether the effect has a length that follows the beat.
        public var usesBeats: Bool { self != .reverb && self != .crush }
    }

    public static let hotCueCount = 8
    /// Loop, beat-jump and effect lengths on offer, in beats.
    public static let beatSizes: [Double] = [1.0 / 16, 1.0 / 8, 1.0 / 4, 1.0 / 2, 1, 2, 4, 8, 16, 32]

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

    // Performance
    /// Hot cue positions in seconds; `nil` where a pad is empty.
    public private(set) var hotCues: [TimeInterval?] = Array(repeating: nil, count: hotCueCount)
    /// When on, hot cues and loops of a beat or more start on the nearest beat.
    public private(set) var quantizeEnabled = true
    /// The loop being repeated, if any.
    public private(set) var loopRange: ClosedRange<TimeInterval>?
    /// Start set with loop-in, waiting for loop-out.
    public private(set) var loopInPoint: TimeInterval?
    public private(set) var loopBeats: Double = 4
    public private(set) var beatJumpBeats: Double = 4
    public private(set) var slipEnabled = false
    public private(set) var isScratching = false
    public var isLooping: Bool { loopRange != nil }

    // Stems
    /// Split tracks into drums, bass, voice and the rest after loading them:
    /// the track plays at once and the parts arrive some seconds later.
    /// Costs more than twice the memory per track. Set by `MixerEngine`.
    public internal(set) var preparesStems = false
    /// Whether the loaded track was split, so the two levels below work.
    public private(set) var hasStems = false
    /// Whether the loaded track is being split right now.
    public private(set) var isSeparatingStems = false
    /// Whether the trained network split the loaded track, and how long it took.
    public private(set) var stemsFromModel = false
    public private(set) var stemSeconds: TimeInterval = 0
    public private(set) var drumsLevel: Float = 1
    /// Everything that is not drums, as one: what mixes made by the app move.
    public private(set) var melodyLevel: Float = 1
    /// Within the melody: the bass, a rough voice (whatever sits in the
    /// middle of the stereo image) and what is left.
    public private(set) var bassLevel: Float = 1
    public private(set) var vocalsLevel: Float = 1
    public private(set) var otherLevel: Float = 1

    /// Whether the deck is sent to the headphones (pre-listen).
    public private(set) var cueEnabled = false

    // Effect
    public private(set) var effect: Effect = .echo
    public private(set) var effectEnabled = false
    public private(set) var effectAmount: Float = 0.5
    public private(set) var effectBeats: Double = 1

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
    /// Called when the cue point or a hot cue is set or cleared by the user,
    /// so they can be saved with the track.
    @ObservationIgnored public var onCuesChanged: (() -> Void)?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var bendOffset: Float = 0
    @ObservationIgnored private var lastBend = Date.distantPast
    @ObservationIgnored private var slipBeforeRoll: Bool?
    @ObservationIgnored private var isCuePreviewing = false

    init(core: CoreHandle, index: Int) {
        self.core = core
        self.index = index
    }

    // MARK: - Loading

    /// Loads an audio file. Pass `known` when the track was analysed before
    /// (with its waveform) to skip the analysis. Returns what was found, or
    /// `nil` if loading failed or a newer load replaced this one.
    @discardableResult
    public func load(url: URL, known: TrackFacts? = nil) async -> TrackFacts? {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        isSeparatingStems = false
        loadError = nil
        defer { if generation == loadGeneration { isLoading = false } }

        do {
            let separatesStems = preparesStems
            let loaded = try await Task.detached(priority: .userInitiated) {
                try await TrackLoader.load(url: url, known: known, separatesStems: separatesStems)
            }.value
            // A newer load started while this one was decoding: drop this result.
            guard generation == loadGeneration else {
                loaded.discard()
                return nil
            }
            dj_deck_load(core.pointer, deckIndex, loaded.handle)
            hasStems = false
            stemsFromModel = false
            stemSeconds = 0
            resetStems()
            if let twin = loaded.stemTwin { separateStems(twin, generation: generation) }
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
            resetPerformanceState()
            return loaded.facts
        } catch {
            guard generation == loadGeneration else { return nil }
            loadError = error.localizedDescription
            return nil
        }
    }

    /// Splits the track that was just loaded while it can already be played,
    /// and gives the deck its stems when they are ready.
    private func separateStems(_ twin: StemTwin, generation: Int) {
        isSeparatingStems = true
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                await TrackLoader.separateStems(twin)
            }.value
            // Another track took the deck meanwhile, or there was no memory.
            guard let self, generation == self.loadGeneration else {
                twin.discard()
                return
            }
            self.isSeparatingStems = false
            guard result.done else {
                twin.discard()
                return
            }
            dj_deck_adopt_stems(self.core.pointer, self.deckIndex, twin.handle)
            self.hasStems = true
            self.stemsFromModel = result.fromModel
            self.stemSeconds = result.seconds
        }
    }

    /// Puts back cue points saved with the track. Call right after `load`.
    public func restoreCues(cuePoint: TimeInterval, hotCues saved: [TimeInterval?]) {
        guard hasTrack else { return }
        self.cuePoint = min(max(cuePoint, 0), duration)
        for pad in hotCues.indices {
            let time = pad < saved.count ? saved[pad] : nil
            hotCues[pad] = time.map { min(max($0, 0), duration) }
        }
    }

    public func unload() {
        loadGeneration += 1
        dj_deck_load(core.pointer, deckIndex, nil)
        hasStems = false
        isSeparatingStems = false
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
        resetPerformanceState()
    }

    /// Hot cues and loops belong to a track. (The library keeps them from Phase 4 on.)
    private func resetPerformanceState() {
        hotCues = Array(repeating: nil, count: Self.hotCueCount)
        loopRange = nil
        loopInPoint = nil
        endScratch()
        if let slipBefore = slipBeforeRoll {
            slipBeforeRoll = nil
            setSlip(slipBefore)
        }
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
        // Jumping out of a loop leaves it; otherwise it would never be reached again.
        if let loopRange, !loopRange.contains(target) { exitLoop() }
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
            onCuesChanged?()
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
        applyTempo()
    }

    private func applyTempo() {
        dj_deck_set_tempo(core.pointer, deckIndex, tempoRatio * (1 + bendOffset))
    }

    /// Pitch bend, as from nudging the edge of a jog wheel: speeds the deck up
    /// (`steps` > 0) or slows it down for as long as calls keep coming, then
    /// returns to the tempo of the fader.
    public func bend(steps: Int) {
        guard hasTrack, steps != 0 else { return }
        bendOffset = min(max(Float(steps) * 0.015, -0.12), 0.12)
        lastBend = Date()
        applyTempo()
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

    // MARK: - Beats

    /// Length of a beat in track time. Half a second when the tempo is unknown.
    private var beatLength: TimeInterval { analysis?.beatInterval ?? 0.5 }

    /// The beat nearest to `time` when quantize is on and the track has a grid.
    private func quantized(_ time: TimeInterval) -> TimeInterval {
        guard quantizeEnabled, let interval = analysis?.beatInterval, let first = analysis?.firstBeatOffset
        else { return time }
        let beat = ((time - first) / interval).rounded()
        return min(max(first + beat * interval, 0), duration)
    }

    public func setQuantize(_ enabled: Bool) {
        quantizeEnabled = enabled
    }

    // MARK: - Hot cues

    /// An empty pad stores the current position; a stored one jumps to it.
    public func hotCuePressed(_ pad: Int) {
        guard hasTrack, hotCues.indices.contains(pad) else { return }
        if let time = hotCues[pad] {
            seek(to: time)
        } else {
            hotCues[pad] = quantized(livePosition())
            onCuesChanged?()
        }
    }

    public func clearHotCue(_ pad: Int) {
        guard hotCues.indices.contains(pad) else { return }
        hotCues[pad] = nil
        onCuesChanged?()
    }

    // MARK: - Loops

    /// Starts a loop of `loopBeats` beats here, or leaves the current loop.
    public func toggleLoop() {
        guard hasTrack else { return }
        if isLooping {
            exitLoop()
        } else {
            // Short rolls start right where they are hit; longer loops on the beat.
            let now = livePosition()
            let start = loopBeats >= 1 ? quantized(now) : now
            setLoop(from: start, to: start + loopBeats * beatLength)
        }
    }

    public func loopIn() {
        guard hasTrack else { return }
        exitLoop()
        loopInPoint = quantized(livePosition())
    }

    public func loopOut() {
        guard hasTrack, let start = loopInPoint else { return }
        setLoop(from: start, to: quantized(livePosition()))
    }

    public func exitLoop() {
        loopRange = nil
        loopInPoint = nil
        dj_deck_clear_loop(core.pointer, deckIndex)
    }

    public func halveLoop() { resizeLoop(step: -1) }
    public func doubleLoop() { resizeLoop(step: 1) }

    public func setLoopBeats(_ beats: Double) {
        loopBeats = beats
        if let loopRange {
            setLoop(from: loopRange.lowerBound, to: loopRange.lowerBound + beats * beatLength)
        }
    }

    private func resizeLoop(step: Int) {
        let sizes = Self.beatSizes
        let current = sizes.firstIndex(of: loopBeats) ?? sizes.count / 2
        let next = min(max(current + step, 0), sizes.count - 1)
        guard next != current else { return }
        loopBeats = sizes[next]
        if let loopRange {
            // Scale what is playing, so loops set by hand resize too.
            let length = (loopRange.upperBound - loopRange.lowerBound) * (step > 0 ? 2 : 0.5)
            setLoop(from: loopRange.lowerBound, to: loopRange.lowerBound + length)
        }
    }

    private func setLoop(from start: TimeInterval, to end: TimeInterval) {
        let start = max(start, 0)
        let end = min(end, duration)
        guard end - start >= 0.005 else { return }
        loopRange = start...end
        loopInPoint = nil
        dj_deck_set_loop(core.pointer, deckIndex, start, end)
    }

    /// Loops an exact region, as when replaying a recorded session.
    public func restoreLoop(from start: TimeInterval, to end: TimeInterval) {
        guard hasTrack else { return }
        setLoop(from: start, to: end)
    }

    /// Loop roll: repeats `beats` beats for as long as the pad is held while
    /// the track carries on underneath, as in slip mode.
    public func beginLoopRoll(beats: Double) {
        guard hasTrack, beats > 0 else { return }
        if slipBeforeRoll == nil { slipBeforeRoll = slipEnabled }
        setSlip(true)
        let start = livePosition()
        setLoop(from: start, to: start + beats * beatLength)
    }

    public func endLoopRoll() {
        guard let slipBefore = slipBeforeRoll else { return }
        slipBeforeRoll = nil
        exitLoop()
        setSlip(slipBefore)
    }

    // MARK: - Beat jump

    public func setBeatJumpBeats(_ beats: Double) {
        beatJumpBeats = beats
    }

    /// Jumps `beatJumpBeats` beats back (`direction` < 0) or forward, keeping
    /// the beat. An active loop moves along.
    public func beatJump(direction: Int, beats: Double? = nil) {
        guard hasTrack, direction != 0 else { return }
        let delta = Double(direction.signum()) * (beats ?? beatJumpBeats) * beatLength
        if let loopRange {
            let start = loopRange.lowerBound + delta
            let end = loopRange.upperBound + delta
            guard start >= 0, end <= duration else { return }
            self.loopRange = start...end
            dj_deck_set_loop(core.pointer, deckIndex, start, end)
        }
        dj_deck_jump(core.pointer, deckIndex, delta)
    }

    // MARK: - Slip and scratch

    public func setSlip(_ enabled: Bool) {
        slipEnabled = enabled
        dj_deck_set_slip(core.pointer, deckIndex, enabled)
    }

    /// Where playback will continue when the loop or scratch ends, while slip
    /// mode is keeping track of it.
    public func liveSlipPosition() -> TimeInterval? {
        let seconds = dj_deck_get_slip_position(core.pointer, deckIndex)
        return seconds >= 0 ? seconds : nil
    }

    /// A finger landed on the record: hold it.
    public func beginScratch() {
        guard hasTrack, !isScratching else { return }
        isScratching = true
        dj_deck_set_scratching(core.pointer, deckIndex, true)
    }

    /// Moves the held record by `seconds` of track time (negative = backwards).
    public func scratch(by seconds: TimeInterval) {
        guard isScratching else { return }
        dj_deck_scratch_move(core.pointer, deckIndex, seconds)
    }

    public func endScratch() {
        guard isScratching else { return }
        isScratching = false
        dj_deck_set_scratching(core.pointer, deckIndex, false)
    }

    // MARK: - Stems

    public func setDrumsLevel(_ level: Float) {
        drumsLevel = min(max(level, 0), 1)
        dj_deck_set_stem_gain(core.pointer, deckIndex, DJ_STEM_DRUMS, drumsLevel)
    }

    public func setMelodyLevel(_ level: Float) {
        melodyLevel = min(max(level, 0), 1)
        dj_deck_set_stem_gain(core.pointer, deckIndex, DJ_STEM_MELODY, melodyLevel)
    }

    public func setBassLevel(_ level: Float) {
        bassLevel = min(max(level, 0), 1)
        dj_deck_set_stem_gain(core.pointer, deckIndex, DJ_STEM_BASS, bassLevel)
    }

    public func setVocalsLevel(_ level: Float) {
        vocalsLevel = min(max(level, 0), 1)
        dj_deck_set_stem_gain(core.pointer, deckIndex, DJ_STEM_VOCALS, vocalsLevel)
    }

    public func setOtherLevel(_ level: Float) {
        otherLevel = min(max(level, 0), 1)
        dj_deck_set_stem_gain(core.pointer, deckIndex, DJ_STEM_OTHER, otherLevel)
    }

    /// Every part back to full: the track as it is.
    public func resetStems() {
        setStems(drums: 1, bass: 1, vocals: 1, other: 1)
    }

    /// Sets the four parts at once, e.g. for "voice only".
    public func setStems(drums: Float, bass: Float, vocals: Float, other: Float) {
        setDrumsLevel(drums)
        setMelodyLevel(1)
        setBassLevel(bass)
        setVocalsLevel(vocals)
        setOtherLevel(other)
    }

    // MARK: - Headphones

    public func setCueEnabled(_ enabled: Bool) {
        cueEnabled = enabled
        dj_deck_set_cue(core.pointer, deckIndex, enabled)
    }

    // MARK: - Effect

    public func setEffect(_ effect: Effect) {
        self.effect = effect
        dj_deck_set_fx_type(core.pointer, deckIndex, effect.rawValue)
    }

    public func setEffectEnabled(_ enabled: Bool) {
        effectEnabled = enabled
        dj_deck_set_fx_enabled(core.pointer, deckIndex, enabled)
    }

    public func setEffectAmount(_ amount: Float) {
        effectAmount = min(max(amount, 0), 1)
        dj_deck_set_fx_amount(core.pointer, deckIndex, effectAmount)
    }

    public func setEffectBeats(_ beats: Double) {
        effectBeats = beats
        dj_deck_set_fx_beats(core.pointer, deckIndex, Float(beats))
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
        if bendOffset != 0, Date().timeIntervalSince(lastBend) > 0.12 {
            bendOffset = 0
            applyTempo()
        }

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
