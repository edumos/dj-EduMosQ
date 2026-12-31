import AVFoundation
import DJCore
import Observation

/// Owns the realtime core and the AVAudioEngine graph that drives it, and
/// publishes engine state for the UI.
@MainActor
@Observable
public final class MixerEngine {
    public enum EngineError: Error {
        case invalidFormat
    }

    public private(set) var isRunning = false
    public private(set) var sampleRate: Double = 0
    public private(set) var bufferDuration: TimeInterval = 0
    public private(set) var outputLatency: TimeInterval = 0
    public private(set) var lastError: String?
    /// The DJ wants sound: set by `start()`, cleared by `stop()`. While it is
    /// set, anything that silences the engine is put right without asking.
    public private(set) var wantsRunning = false
    /// Something else has the sound for now: a call, an alarm, another app.
    public private(set) var isInterrupted = false
    /// How many times the sound was brought back without the DJ doing anything.
    public private(set) var recoveries = 0

    /// Deck A and deck B.
    public let decks: [Deck]

    public let sampler: Sampler
    public let recorder: Recorder
    /// Speaks to the DJ through the headphones.
    public let voice: CopilotVoice
    /// Whether the copilot may speak. Remembered between launches.
    public private(set) var copilotVoiceEnabled = false
    private static let copilotVoiceKey = "copilotVoice"
    /// Speech is only heard where there is a headphone mix to carry it.
    public var canSpeakPrivately: Bool { hasHeadphoneOutput || splitCueEnabled }

    /// Channels of the output in use. Four or more means the audio interface
    /// has a separate headphone output, on channels 3 and 4.
    public private(set) var outputChannelCount = 2
    public var hasHeadphoneOutput: Bool { outputChannelCount >= 4 }
    /// Where the sound is going, as the system names it. Worth a look when a
    /// television is connected: the system may send the sound there.
    public private(set) var outputName: String?
    /// Headphones: 0 = pre-listened decks only, 1 = master only.
    public private(set) var cueMix: Float = 0
    /// Headphone volume knob position, 0…1.
    public private(set) var phonesVolume: Float = 0.8
    /// Headphone mix on the left channel and master on the right, for a
    /// splitter cable on an ordinary stereo output.
    public private(set) var splitCueEnabled = false
    /// Whether a second stereo output is used for headphones when there is
    /// one. Remembered between launches.
    public private(set) var usesHeadphoneOutput = true
    private static let headphoneOutputKey = "usesHeadphoneOutput"
    /// Split tracks into drums and melody as they are loaded. Remembered
    /// between launches. Applies to tracks loaded from then on.
    public private(set) var preparesStems = false
    private static let stemsKey = "preparesStems"

    /// Master graphic equaliser: gain per band in decibels, low to high.
    /// Remembered between launches.
    public private(set) var graphicEQ: [Float] = Array(repeating: 0, count: Int(DJ_GRAPHIC_EQ_BAND_COUNT))
    public private(set) var graphicEQEnabled = true
    public static let graphicEQBandCount = Int(DJ_GRAPHIC_EQ_BAND_COUNT)
    public static let graphicEQRange: ClosedRange<Float> = -12...12
    /// Centre frequency of each band in Hz.
    public static let graphicEQFrequencies: [Double] = (0..<Int(DJ_GRAPHIC_EQ_BAND_COUNT)).map {
        dj_graphic_eq_frequency(Int32($0))
    }
    private static let graphicEQKey = "graphicEQ"
    private static let graphicEQEnabledKey = "graphicEQEnabled"

    /// -1 = deck A only, 0 = centre, +1 = deck B only.
    public private(set) var crossfader: Float = 0
    public private(set) var masterGain: Float = 1
    public private(set) var testToneEnabled = false
    public private(set) var testToneFrequency: Float = 440

    /// Linear master peak per channel, with decay applied for display.
    public private(set) var peakLeft: Float = 0
    public private(set) var peakRight: Float = 0

    private let core: CoreHandle
    private let engine = AVAudioEngine()
    @ObservationIgnored private var sourceNode: AVAudioSourceNode?
    @ObservationIgnored private var configurationObserver: NSObjectProtocol?
    @ObservationIgnored private var displayTimer: Timer?
    #if os(iOS)
    private let session = AudioSessionManager()
    #endif

    public init() {
        let core = CoreHandle(sampleRate: 48_000)
        self.core = core
        decks = (0..<Int(DJ_DECK_COUNT)).map { Deck(core: core, index: $0) }
        sampler = Sampler(core: core)
        recorder = Recorder(core: core)
        voice = CopilotVoice(core: core)
        copilotVoiceEnabled = UserDefaults.standard.bool(forKey: Self.copilotVoiceKey)
        usesHeadphoneOutput = UserDefaults.standard.object(forKey: Self.headphoneOutputKey) as? Bool ?? true
        dj_engine_set_phones_gain(core.pointer, phonesVolume * phonesVolume)
        setPreparesStems(UserDefaults.standard.bool(forKey: Self.stemsKey))
        // On unless the user turned it off.
        keepsSoundLocal = UserDefaults.standard.object(forKey: Self.soundLocalKey) as? Bool ?? true
        forcesWiredOutput = UserDefaults.standard.bool(forKey: Self.wiredOutputKey)
        #if os(iOS)
        session.keepsSoundLocal = keepsSoundLocal
        session.forcesWiredOutput = forcesWiredOutput
        #endif
        if let saved = UserDefaults.standard.array(forKey: Self.graphicEQKey) as? [Double] {
            setGraphicEQ(saved.map { Float($0) })
        }
        setGraphicEQEnabled(UserDefaults.standard.object(forKey: Self.graphicEQEnabledKey) as? Bool ?? true)
        if let saved = UserDefaults.standard.array(forKey: Self.eqProfileKey) as? [Double], saved.count == 3 {
            eqProfile = saved.map { Float($0) }
        }
        keepsEQProfile = UserDefaults.standard.bool(forKey: Self.keepsEQKey)
        if keepsEQProfile {
            for band in Self.eqBands {
                for deck in decks { deck.setEQ(band, eqProfile[Int(band.rawValue)]) }
            }
        }

        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }

        #if os(iOS)
        session.onEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        #endif
    }

    deinit {
        // Stopping is synchronous, so the render thread is gone before the core can be freed.
        engine.stop()
        displayTimer?.invalidate()
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    // MARK: - Lifecycle

    public func start() {
        wantsRunning = true
        do {
            #if os(iOS)
            try session.activate()
            #endif
            try rebuildGraphAndStart()
            lastError = nil
        } catch {
            isRunning = false
            lastError = error.localizedDescription
        }
    }

    public func stop() {
        wantsRunning = false
        halt()
    }

    /// Stops the sound without forgetting that the DJ wants it.
    private func halt() {
        engine.stop()
        isRunning = false
    }

    /// Brings the sound back if it stopped by itself: an interface unplugged
    /// in the middle of a set, a failed restart, the system's audio restarted.
    /// Meant to be called every few seconds. Returns whether it had to act.
    @discardableResult
    public func recoverIfNeeded() -> Bool {
        guard wantsRunning, !isInterrupted, !engine.isRunning else { return false }
        start()
        if isRunning { recoveries += 1 }
        return true
    }

    /// Takes the sound back after an interruption the system never said was
    /// over, which happens: called when the app comes back to the front.
    public func wake() {
        guard wantsRunning, !engine.isRunning else { return }
        isInterrupted = false
        start()
        if isRunning { recoveries += 1 }
    }

    // MARK: - Controls

    public func setCrossfader(_ position: Float) {
        crossfader = min(max(position, -1), 1)
        dj_engine_set_crossfader(core.pointer, crossfader)
    }

    public func setMasterGain(_ gain: Float) {
        dj_engine_set_master_gain(core.pointer, gain)
        masterGain = dj_engine_get_master_gain(core.pointer)
    }

    public func setCueMix(_ mix: Float) {
        cueMix = min(max(mix, 0), 1)
        dj_engine_set_cue_mix(core.pointer, cueMix)
    }

    public func setPhonesVolume(_ volume: Float) {
        phonesVolume = min(max(volume, 0), 1)
        dj_engine_set_phones_gain(core.pointer, phonesVolume * phonesVolume)
    }

    public func setCopilotVoiceEnabled(_ enabled: Bool) {
        copilotVoiceEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.copilotVoiceKey)
        if !enabled { voice.stop() }
    }

    /// Says `text` to the DJ, if the voice is on and there are headphones
    /// that the audience cannot hear.
    public func announce(_ text: String) {
        guard copilotVoiceEnabled, canSpeakPrivately, isRunning else { return }
        voice.speak(text)
    }

    public func setSplitCue(_ enabled: Bool) {
        splitCueEnabled = enabled
        dj_engine_set_split_cue(core.pointer, enabled)
    }

    /// When on, low, mid and high are one setting for every deck, and
    /// automatic mixes come back to it instead of to the centre: every song
    /// sounds with the same equalisation.
    public private(set) var keepsEQProfile = false
    /// The equalisation kept for every song: low, mid and high, as knob
    /// positions from -1 to 1.
    public private(set) var eqProfile: [Float] = [0, 0, 0]
    private static let keepsEQKey = "keepsEQProfile"
    private static let eqProfileKey = "eqProfile"
    private static let eqBands: [Deck.EQBand] = [.low, .mid, .high]

    /// Turning it on takes the equalisation of the deck that is playing.
    public func setKeepsEQProfile(_ enabled: Bool) {
        keepsEQProfile = enabled
        UserDefaults.standard.set(enabled, forKey: Self.keepsEQKey)
        guard enabled else { return }
        let source = decks.first { $0.isPlaying } ?? decks[0]
        let values = Self.eqBands.map { source.eq($0) }
        for (band, value) in zip(Self.eqBands, values) { setEQ(band, value, on: source) }
    }

    /// Moves a band of a deck by hand. With the equalisation kept for every
    /// song, the other decks follow.
    public func setEQ(_ band: Deck.EQBand, _ value: Float, on deck: Deck) {
        guard keepsEQProfile else {
            deck.setEQ(band, value)
            return
        }
        let knob = min(max(value, -1), 1)
        eqProfile[Int(band.rawValue)] = knob
        for each in decks { each.setEQ(band, knob) }
        UserDefaults.standard.set(eqProfile.map { Double($0) }, forKey: Self.eqProfileKey)
    }

    /// Where a band rests when nothing is being mixed.
    public func restingEQ(_ band: Deck.EQBand) -> Float {
        keepsEQProfile ? eqProfile[Int(band.rawValue)] : 0
    }

    /// The position of a band that a mix wants moved by `amount` from its
    /// rest: 0 leaves it there, -1 closes it whatever the rest is.
    public func eqPosition(_ band: Deck.EQBand, moved amount: Float) -> Float {
        let rest = restingEQ(band)
        if amount >= 0 { return min(rest + amount, 1) }
        return rest + amount * (1 + rest)
    }

    public func setGraphicEQBand(_ band: Int, decibels: Float) {
        guard graphicEQ.indices.contains(band), decibels.isFinite else { return }
        let range = Self.graphicEQRange
        let value = min(max(decibels, range.lowerBound), range.upperBound)
        graphicEQ[band] = value
        dj_engine_set_graphic_eq_band(core.pointer, Int32(band), value)
        UserDefaults.standard.set(graphicEQ.map { Double($0) }, forKey: Self.graphicEQKey)
    }

    /// Sets every band at once; missing bands are set flat.
    public func setGraphicEQ(_ decibels: [Float]) {
        for band in 0..<Self.graphicEQBandCount {
            setGraphicEQBand(band, decibels: band < decibels.count ? decibels[band] : 0)
        }
    }

    public func setGraphicEQEnabled(_ enabled: Bool) {
        graphicEQEnabled = enabled
        dj_engine_set_graphic_eq_enabled(core.pointer, enabled)
        UserDefaults.standard.set(enabled, forKey: Self.graphicEQEnabledKey)
    }

    public func setUsesHeadphoneOutput(_ enabled: Bool) {
        guard enabled != usesHeadphoneOutput else { return }
        usesHeadphoneOutput = enabled
        UserDefaults.standard.set(enabled, forKey: Self.headphoneOutputKey)
        if isRunning { start() }
    }

    /// Split with the trained network (cleaner, slower) rather than with
    /// the plain method. Takes effect on the next track loaded.
    public private(set) var usesStemModel = TrackLoader.usesStemModel

    public func setUsesStemModel(_ enabled: Bool) {
        usesStemModel = enabled
        UserDefaults.standard.set(enabled, forKey: TrackLoader.stemModelKey)
    }

    public func setPreparesStems(_ enabled: Bool) {
        preparesStems = enabled
        UserDefaults.standard.set(enabled, forKey: Self.stemsKey)
        for deck in decks { deck.preparesStems = enabled }
    }

    public func toggleRecording() {
        if recorder.isRecording {
            recorder.stop()
        } else if isRunning {
            recorder.start(sampleRate: sampleRate)
        }
    }

    /// Pink noise on the master, after the equaliser, to measure the room.
    public func setTestNoise(_ enabled: Bool) {
        dj_engine_set_test_noise(core.pointer, enabled)
    }

    /// The sound is going to a television or loudspeaker over AirPlay.
    public var isOnAirPlay: Bool {
        #if os(iOS)
        return session.isOnAirPlay
        #else
        return false
        #endif
    }

    /// The outputs and the session as the system reports them right now.
    public var routeDetail: String {
        #if os(iOS)
        return session.routeDetail
        #else
        return ""
        #endif
    }

    /// When on, the music stays in the loudspeakers while a television shows
    /// the screen over AirPlay.
    public private(set) var keepsSoundLocal = true
    private static let soundLocalKey = "keepsSoundLocal"

    public func setKeepsSoundLocal(_ enabled: Bool) {
        keepsSoundLocal = enabled
        UserDefaults.standard.set(enabled, forKey: Self.soundLocalKey)
        #if os(iOS)
        session.keepsSoundLocal = enabled
        if isRunning { start() }
        #endif
    }

    /// When on, the sound can only leave through something with a cable:
    /// the stronger way of keeping it out of a television on AirPlay.
    public private(set) var forcesWiredOutput = false
    private static let wiredOutputKey = "forcesWiredOutput"

    public func setForcesWiredOutput(_ enabled: Bool) {
        forcesWiredOutput = enabled
        UserDefaults.standard.set(enabled, forKey: Self.wiredOutputKey)
        #if os(iOS)
        session.forcesWiredOutput = enabled
        if isRunning { start() }
        #endif
    }

    /// Whether the microphone is open.
    public var isMeasuring: Bool {
        #if os(iOS)
        return session.recordsInput
        #else
        return false
        #endif
    }

    /// Opens the microphone for a room measurement, or closes it again.
    /// Restarts the audio engine, which interrupts the sound for a moment.
    public func setMeasuring(_ measuring: Bool) {
        #if os(iOS)
        guard session.recordsInput != measuring else { return }
        session.recordsInput = measuring
        if isRunning { start() }
        #endif
    }

    public func setTestTone(enabled: Bool, frequency: Float? = nil) {
        testToneEnabled = enabled
        if let frequency { testToneFrequency = frequency }
        dj_engine_set_test_tone(core.pointer, testToneEnabled, testToneFrequency)
    }

    // MARK: - Graph

    private func rebuildGraphAndStart() throws {
        engine.stop()
        if let sourceNode {
            engine.detach(sourceNode)
            self.sourceNode = nil
        }

        let hardwareFormat = engine.outputNode.outputFormat(forBus: 0)
        let rate = hardwareFormat.sampleRate > 0 ? hardwareFormat.sampleRate : 48_000
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            throw EngineError.invalidFormat
        }
        // A recording cannot change sample rate half way through.
        if recorder.isRecording, rate != sampleRate { recorder.stop() }

        dj_engine_set_sample_rate(core.pointer, rate)
        // Four or more hardware channels: feed the output directly in its own
        // format, master on 1-2 and headphones on 3-4. Otherwise plain stereo.
        let separatePhones = usesHeadphoneOutput && hardwareFormat.channelCount >= 4
            && hardwareFormat.sampleRate > 0 && !hardwareFormat.isInterleaved
            && hardwareFormat.commonFormat == .pcmFormatFloat32
        let node: AVAudioSourceNode
        if separatePhones {
            node = Self.makeSourceNode(core: core, format: hardwareFormat)
            engine.attach(node)
            engine.connect(node, to: engine.outputNode, format: hardwareFormat)
        } else {
            node = Self.makeSourceNode(core: core, format: stereo)
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: stereo)
        }
        engine.prepare()
        try engine.start()

        sourceNode = node
        sampleRate = rate
        outputChannelCount = separatePhones ? Int(hardwareFormat.channelCount) : 2
        #if os(iOS)
        outputName = session.outputName
        #endif
        isRunning = true
        refreshSessionStats()
        startDisplayTimer()
    }

    /// Built outside the main actor on purpose: the render block runs on the
    /// realtime audio thread and must not inherit actor isolation. It captures
    /// only the raw pointer, so rendering never touches Swift reference
    /// counting; `deinit` stops the engine before the core can go away.
    private nonisolated static func makeSourceNode(
        core: CoreHandle, format: AVAudioFormat
    ) -> AVAudioSourceNode {
        let pointer = core.pointer
        return AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else { return noErr }
            guard buffers.count >= 4,
                  let phonesLeft = buffers[2].mData?.assumingMemoryBound(to: Float.self),
                  let phonesRight = buffers[3].mData?.assumingMemoryBound(to: Float.self)
            else {
                dj_engine_render(pointer, left, right, Int32(frameCount))
                return noErr
            }
            dj_engine_render_with_phones(pointer, left, right, phonesLeft, phonesRight, Int32(frameCount))
            // Any further outputs of the interface stay silent.
            for index in 4..<buffers.count {
                if let data = buffers[index].mData {
                    memset(data, 0, Int(buffers[index].mDataByteSize))
                }
            }
            return noErr
        }
    }

    /// The system stops the engine when the output route or its format changes
    /// (headphones, Bluetooth, USB interface), so rebuild at the new rate.
    private func handleConfigurationChange() {
        guard wantsRunning, !isInterrupted else { return }
        start()
    }

    #if os(iOS)
    private func handle(_ event: AudioSessionManager.Event) {
        switch event {
        case .interruptionBegan:
            guard wantsRunning else { return }
            isInterrupted = true
            halt()
        case .interruptionEnded:
            // A set goes on whatever the system suggests about resuming.
            guard isInterrupted else { return }
            isInterrupted = false
            if wantsRunning {
                start()
                if isRunning { recoveries += 1 }
            }
        case .mediaServicesReset:
            isInterrupted = false
            if wantsRunning { start() }
        case .routeChanged:
            if session.shouldLeaveAirPlay {
                // The television took the sound along with the picture: take it back.
                start()
            } else {
                outputName = session.outputName
                refreshSessionStats()
            }
        }
    }
    #endif

    private func refreshSessionStats() {
        #if os(iOS)
        bufferDuration = session.ioBufferDuration
        outputLatency = session.outputLatency
        #else
        outputLatency = engine.outputNode.presentationLatency
        #endif
    }

    // MARK: - Display refresh

    /// Runs for the life of the engine object, also while stopped, so meters
    /// fall back to zero and loaded tracks are released promptly.
    private func startDisplayTimer() {
        guard displayTimer == nil else { return }
        displayTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDisplay() }
        }
    }

    private func refreshDisplay() {
        dj_engine_collect_garbage(core.pointer)

        let decay: Float = 0.85
        let left = Deck.meterValue(dj_engine_get_peak(core.pointer, 0), previous: peakLeft * decay)
        let right = Deck.meterValue(dj_engine_get_peak(core.pointer, 1), previous: peakRight * decay)
        if left != peakLeft { peakLeft = left }
        if right != peakRight { peakRight = right }

        for deck in decks { deck.refresh() }
        sampler.refresh()
        recorder.refresh()
    }
}
