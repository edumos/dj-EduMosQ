#if os(iOS)
import AVFoundation

/// Configures the shared audio session for low-latency playback that keeps
/// running in the background, and reports interruptions and route changes.
public final class AudioSessionManager {
    public enum Event: Sendable {
        case interruptionBegan
        case interruptionEnded(shouldResume: Bool)
        case routeChanged
    }

    /// Called on the main queue.
    public var onEvent: ((Event) -> Void)?

    /// Open the microphone as well, with the system's processing off, to
    /// measure the room. Takes effect on the next `activate()`.
    public var recordsInput = false

    private var observers: [NSObjectProtocol] = []
    private var session: AVAudioSession { .sharedInstance() }

    public init() {}

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    public var sampleRate: Double { session.sampleRate }
    public var ioBufferDuration: TimeInterval { session.ioBufferDuration }
    public var outputLatency: TimeInterval { session.outputLatency }
    /// Name of the output the sound is going to: the speaker, an audio
    /// interface, a television on HDMI…
    public var outputName: String? { session.currentRoute.outputs.first?.portName }

    /// Safe to call repeatedly, e.g. to reactivate after an interruption.
    public func activate(preferredBufferDuration: TimeInterval = 0.005) throws {
        if recordsInput {
            // Keep every way out that plain playback has: a television over
            // AirPlay or a wireless loudspeaker must not drop out when the
            // microphone opens.
            try session.setCategory(
                .playAndRecord, mode: .measurement,
                options: [.defaultToSpeaker, .allowAirPlay, .allowBluetoothA2DP]
            )
        } else {
            try session.setCategory(.playback, mode: .default, options: [])
        }
        // A preference only: the system picks the closest duration the route supports.
        try session.setPreferredIOBufferDuration(preferredBufferDuration)
        try session.setActive(true)
        // With an audio interface that has more than one stereo output (a DJ
        // controller), ask for two pairs: master and headphones. Not fatal if refused.
        let wanted = min(session.maximumOutputNumberOfChannels, 4)
        if wanted > 2 { try? session.setPreferredOutputNumberOfChannels(wanted) }
        observeIfNeeded()
    }

    private func observeIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default

        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            switch type {
            case .began:
                self?.onEvent?(.interruptionBegan)
            case .ended:
                let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                self?.onEvent?(.interruptionEnded(shouldResume: options.contains(.shouldResume)))
            @unknown default:
                break
            }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
        ) { [weak self] _ in
            self?.onEvent?(.routeChanged)
        })
    }
}
#endif
