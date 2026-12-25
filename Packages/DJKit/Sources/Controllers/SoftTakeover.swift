import Foundation

/// Decides whether a fader on the controller may move a value that the app
/// can also change by itself. After SYNC sets the tempo, the fader no longer
/// matches it; without this, the slightest tremble of the fader would throw
/// the tempo back to where the fader sits.
public struct SoftTakeover: Sendable {
    /// How far the fader has to travel, out of a range of -1…1, to take the
    /// value back after the app changed it.
    public var threshold: Float
    /// Position of the fader the last time it set the value.
    private var held: Float?

    public init(threshold: Float = 0.03) {
        self.threshold = threshold
    }

    /// `true` if the fader, now at `hardware`, should set the value, which
    /// is at `current` in the app.
    public mutating func accepts(hardware: Float, current: Float) -> Bool {
        guard let held else {
            self.held = hardware
            return true
        }
        let appMovedIt = abs(current - held) > 0.0005
        if appMovedIt, abs(hardware - held) < threshold { return false }
        self.held = hardware
        return true
    }
}
