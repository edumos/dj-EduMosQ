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

    /// Deck A and deck B.
    public let decks: [Deck]

    public let sampler: Sampler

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
        engine.stop()
        isRunning = false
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

        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let rate = hardwareRate > 0 ? hardwareRate : 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            throw EngineError.invalidFormat
        }

        dj_engine_set_sample_rate(core.pointer, rate)
        let node = Self.makeSourceNode(core: core, format: format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()

        sourceNode = node
        sampleRate = rate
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
            dj_engine_render(pointer, left, right, Int32(frameCount))
            return noErr
        }
    }

    /// The system stops the engine when the output route or its format changes
    /// (headphones, Bluetooth, USB interface), so rebuild at the new rate.
    private func handleConfigurationChange() {
        guard isRunning else { return }
        start()
    }

    #if os(iOS)
    private func handle(_ event: AudioSessionManager.Event) {
        switch event {
        case .interruptionBegan:
            stop()
        case .interruptionEnded(let shouldResume):
            if shouldResume { start() }
        case .routeChanged:
            refreshSessionStats()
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
    }
}
