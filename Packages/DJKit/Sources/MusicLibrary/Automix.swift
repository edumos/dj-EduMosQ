import Foundation

public struct AutomixSettings: Equatable, Sendable {
    /// Length of the crossfade between two tracks, in seconds.
    public var transitionSeconds: Double = 16
    /// Match the incoming track's tempo and beats to the one playing.
    public var matchesTempo = true

    public init() {}
}

/// What automix needs to know about a deck on each pass.
public struct AutomixDeckState: Equatable, Sendable {
    public var isPlaying: Bool
    /// Seconds until the track ends at its current speed.
    public var remaining: TimeInterval

    public init(isPlaying: Bool, remaining: TimeInterval) {
        self.isPlaying = isPlaying
        self.remaining = remaining
    }
}

/// What automix asks the app to do.
public enum AutomixCommand: Equatable, Sendable {
    /// Load the track; report the outcome with `Automix.loadFinished`.
    case load(UUID, deck: Int)
    /// Start the deck, first matching it to deck `matching` if given.
    case play(deck: Int, matching: Int?)
    case pause(deck: Int)
    /// -1 = deck 0 only … +1 = deck 1 only.
    case crossfader(Float)
}

/// Plays a queue of tracks by itself, alternating between two decks and
/// crossfading from one to the next. Pure logic: feed it the state of the
/// decks a few times a second and carry out the commands it returns.
public struct Automix: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case off
        /// Waiting for the first track to load on a deck.
        case starting(deck: Int)
        case playing(deck: Int)
        case mixing(from: Int, to: Int)
    }

    /// When to leave the playing track and for how long to mix, worked out by
    /// the app for this pair of tracks.
    public struct PlannedMix: Equatable, Sendable {
        /// Seconds before the end of the playing track at which the mix starts.
        public var startRemaining: TimeInterval
        /// Length of the mix, in seconds.
        public var length: TimeInterval
        /// The playing track is held in a loop for the mix, so the mix may
        /// last longer than what is left of the track.
        public var holds: Bool

        public init(startRemaining: TimeInterval, length: TimeInterval, holds: Bool = false) {
            self.startRemaining = startRemaining
            self.length = length
            self.holds = holds
        }
    }

    public var settings = AutomixSettings()
    /// Replaces `settings.transitionSeconds` for the next mix. Cleared when
    /// that mix starts.
    public var plannedMix: PlannedMix?
    public private(set) var phase = Phase.off
    public private(set) var queue: [UUID] = []
    /// Index in `queue` of the next track that has not been sent to a deck.
    public private(set) var nextIndex = 0

    private enum LoadStatus: Equatable, Sendable {
        case pending, ready
    }

    /// The track sent to the deck that is not playing, and whether it arrived.
    private var incoming: (track: UUID, deck: Int, status: LoadStatus)?
    private var skipRequested = false
    private var mixLength: TimeInterval = 0
    private var mixStartRemaining: TimeInterval = 0

    public init() {}

    public static func == (a: Automix, b: Automix) -> Bool {
        a.settings == b.settings && a.phase == b.phase && a.queue == b.queue && a.nextIndex == b.nextIndex
            && a.incoming?.track == b.incoming?.track && a.incoming?.deck == b.incoming?.deck
            && a.incoming?.status == b.incoming?.status
    }

    public var isRunning: Bool { phase != .off }

    /// Whether the next track is loaded and waiting for its moment.
    public var isIncomingReady: Bool { incoming?.status == .ready }

    /// The track that will play next: loaded and waiting, or still in the queue.
    public var upNext: UUID? {
        if case .mixing = phase { return nextIndex < queue.count ? queue[nextIndex] : nil }
        return incoming?.track ?? (nextIndex < queue.count ? queue[nextIndex] : nil)
    }

    // MARK: - Control

    /// Starts working through `queue`. If a deck is already playing, automix
    /// carries on from it; otherwise the first track starts on deck 0.
    public mutating func start(queue: [UUID], decks: [AutomixDeckState]) -> [AutomixCommand] {
        guard decks.count == 2, !queue.isEmpty else { return [] }
        self.queue = queue
        nextIndex = 0
        incoming = nil
        skipRequested = false
        plannedMix = nil

        if let playing = decks.firstIndex(where: \.isPlaying) {
            phase = .playing(deck: playing)
            return []
        }
        phase = .starting(deck: 0)
        return sendNext(to: 0)
    }

    public mutating func stop() {
        phase = .off
        incoming = nil
        skipRequested = false
        plannedMix = nil
    }

    /// Moves on to the next track now, with a short crossfade.
    public mutating func skip() {
        if case .playing = phase { skipRequested = true }
    }

    /// Report the result of a `.load` command.
    public mutating func loadFinished(track: UUID, deck: Int, success: Bool) {
        guard let incoming, incoming.track == track, incoming.deck == deck else { return }
        if success {
            self.incoming = (track: track, deck: deck, status: .ready)
        } else {
            self.incoming = nil
        }
    }

    private mutating func sendNext(to deck: Int) -> [AutomixCommand] {
        guard nextIndex < queue.count else { return [] }
        let track = queue[nextIndex]
        nextIndex += 1
        incoming = (track: track, deck: deck, status: .pending)
        return [.load(track, deck: deck)]
    }

    private static func side(of deck: Int) -> Float { deck == 0 ? -1 : 1 }

    // MARK: - Each pass

    public mutating func tick(decks: [AutomixDeckState]) -> [AutomixCommand] {
        guard decks.count == 2 else { return [] }
        switch phase {
        case .off:
            return []

        case .starting(let deck):
            guard let incoming else {
                // The track failed to load: try the next one, or give up.
                let commands = sendNext(to: deck)
                if commands.isEmpty { stop() }
                return commands
            }
            guard incoming.status == .ready else { return [] }
            self.incoming = nil
            phase = .playing(deck: deck)
            return [.crossfader(Self.side(of: deck)), .play(deck: deck, matching: nil)]

        case .playing(let deck):
            let other = 1 - deck
            let current = decks[deck]
            guard let incoming else {
                let commands = sendNext(to: other)
                // Nothing left to play and the last track has ended: done.
                if commands.isEmpty, !current.isPlaying { stop() }
                return commands
            }
            guard incoming.status == .ready else { return [] }

            // A skip does not wait for the planned moment.
            let planned = skipRequested ? nil : plannedMix
            let ending = current.remaining <= (planned?.startRemaining ?? settings.transitionSeconds)
            guard ending || skipRequested || !current.isPlaying else { return [] }
            let wanted = skipRequested
                ? min(settings.transitionSeconds, 4)
                : (planned?.length ?? settings.transitionSeconds)
            let holds = planned?.holds == true
            skipRequested = false
            plannedMix = nil
            self.incoming = nil
            mixStartRemaining = max(current.remaining, 0)
            mixLength = max(holds ? wanted : min(wanted, mixStartRemaining), 0.01)
            phase = .mixing(from: deck, to: other)
            let matching = settings.matchesTempo && current.isPlaying ? deck : nil
            return [.play(deck: other, matching: matching)]

        case .mixing(let from, let to):
            let outgoing = decks[from]
            var progress = (mixStartRemaining - outgoing.remaining) / mixLength
            if !outgoing.isPlaying { progress = 1 }
            progress = min(max(progress, 0), 1)
            let position = Self.side(of: from) + (Self.side(of: to) - Self.side(of: from)) * Float(progress)
            guard progress >= 1 else { return [.crossfader(position)] }
            phase = .playing(deck: to)
            return [.crossfader(Self.side(of: to)), .pause(deck: from)]
        }
    }
}
