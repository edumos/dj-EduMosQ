#if os(iOS)
import AVFoundation

/// Configures the shared audio session for low-latency playback that keeps
/// running in the background, and reports interruptions and route changes.
public final class AudioSessionManager {
    public enum Event: Sendable {
        case interruptionBegan
        case interruptionEnded(shouldResume: Bool)
        case routeChanged
        /// The system's audio was restarted under the app.
        case mediaServicesReset
    }

    /// Called on the main queue.
    public var onEvent: ((Event) -> Void)?

    /// Open the microphone as well, with the system's processing off, to
    /// measure the room. Takes effect on the next `activate()`.
    public var recordsInput = false

    /// Keep the music out of a television that is showing the screen over
    /// AirPlay: a DJ's sound belongs in the loudspeakers, and AirPlay would
    /// also make it late. Takes effect on the next `activate()`.
    public var keepsSoundLocal = true
    /// A stronger way of doing the same, for when the first is not enough:
    /// a session that only knows outputs with a cable (a controller, an
    /// audio interface, headphones), which AirPlay is not one of. Takes
    /// effect on the next `activate()`.
    public var forcesWiredOutput = false
    /// Set once the sound was found going to AirPlay and was taken back.
    public private(set) var blocksAirPlay = false

    /// The sound is going to a television or loudspeaker over AirPlay.
    public var isOnAirPlay: Bool {
        session.currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    /// How the system describes the outputs and the session, to find out
    /// why the sound goes where it goes.
    public var routeDetail: String {
        let outputs = session.currentRoute.outputs.map { "\($0.portName) [\($0.portType.rawValue)]" }
        var category = session.category == .playAndRecord ? String(localized: "reproducir y escuchar") : String(localized: "solo reproducir")
        if session.category == .multiRoute { category = String(localized: "salidas por cable") }
        let airPlay = session.categoryOptions.contains(.allowAirPlay) || session.category == .playback
        let state = airPlay ? String(localized: "permitido") : String(localized: "bloqueado")
        return (outputs.isEmpty ? String(localized: "sin salida") : outputs.joined(separator: " + "))
            + " · \(category) · AirPlay \(state)"
    }

    /// The sound has just gone to AirPlay and should be taken back.
    public var shouldLeaveAirPlay: Bool { keepsSoundLocal && !blocksAirPlay && isOnAirPlay }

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
        if !keepsSoundLocal {
            blocksAirPlay = false
        } else if isOnAirPlay {
            blocksAirPlay = true
        }
        var forced = false
        // Wanting the sound in the television rules the cable-only session out.
        if forcesWiredOutput, keepsSoundLocal, !recordsInput {
            // Not fatal if the system refuses: the usual way follows.
            forced = (try? session.setCategory(.multiRoute, mode: .default, options: [])) != nil
        }
        if forced {
            // Nothing more to choose.
        } else if recordsInput || blocksAirPlay {
            // Plain playback always follows AirPlay. This category only does
            // when asked to, which is how the sound is kept in the
            // loudspeakers while the television shows the picture.
            var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP]
            if !blocksAirPlay { options.insert(.allowAirPlay) }
            try session.setCategory(.playAndRecord, mode: recordsInput ? .measurement : .default, options: options)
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

        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main
        ) { [weak self] _ in
            self?.onEvent?(.mediaServicesReset)
        })
    }
}
#endif
