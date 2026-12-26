import Foundation

/// Watches for the one thing that must not happen at a party: the music
/// running out. Pure logic: give it the state of the decks a few times a
/// second and it says how close silence is.
public enum SilenceGuard {
    public struct DeckState: Equatable, Sendable {
        public var isPlaying: Bool
        public var hasTrack: Bool
        /// Seconds until the track ends at its current speed; infinite while
        /// it is in a loop.
        public var remaining: TimeInterval

        public init(isPlaying: Bool, hasTrack: Bool, remaining: TimeInterval) {
            self.isPlaying = isPlaying
            self.hasTrack = hasTrack
            self.remaining = remaining
        }
    }

    public enum Verdict: Equatable, Sendable {
        case fine
        /// `deck` is the last one playing and is `seconds` from its end.
        case endingSoon(deck: Int, seconds: TimeInterval)
        /// `deck` is about to end with nothing to follow it: act now.
        case rescue(deck: Int)
        /// `deck` played to its end and nothing is playing.
        case silent(deck: Int)
    }

    /// - Parameters:
    ///   - warnSeconds: how long before the end the DJ is told.
    ///   - rescueSeconds: how long before the end something has to be done.
    public static func verdict(
        decks: [DeckState], warnSeconds: TimeInterval = 30, rescueSeconds: TimeInterval = 10
    ) -> Verdict {
        let playing = decks.indices.filter { decks[$0].isPlaying && decks[$0].hasTrack }
        // With two decks playing, the one with more music left is what counts.
        if let last = playing.max(by: { decks[$0].remaining < decks[$1].remaining }) {
            let left = decks[last].remaining
            if left > warnSeconds { return .fine }
            return left > rescueSeconds ? .endingSoon(deck: last, seconds: left) : .rescue(deck: last)
        }
        // Nothing playing. A deck stopped at its very end ran out; one paused
        // anywhere else was stopped by the DJ, who knows what they are doing.
        if let ended = decks.indices.first(where: { decks[$0].hasTrack && decks[$0].remaining < 0.5 }) {
            return .silent(deck: ended)
        }
        return .fine
    }
}
