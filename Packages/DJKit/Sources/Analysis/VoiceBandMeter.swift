import Foundation

/// Measures how loud the band of the human voice is in what a microphone
/// hears. While the music is pulled back to its bass, what is left in this
/// band is mostly the crowd.
public struct VoiceBandMeter: Sendable {
    /// Roughly the band where singing and shouting carry.
    public static let lowCut = 500.0
    public static let highCut = 4_000.0

    private var highPass1 = 0.0, highPass2 = 0.0, previous1 = 0.0, previous2 = 0.0
    private var lowPass = 0.0
    private var smoothed = 0.0

    public init() {}

    /// Feeds a block of samples and returns the level so far, 0…1.
    public mutating func process(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> Double {
        guard sampleRate > 0, !samples.isEmpty else { return level }
        let step = 1 / sampleRate
        let highRC = 1 / (2 * Double.pi * Self.lowCut)
        let lowRC = 1 / (2 * Double.pi * Self.highCut)
        let highAlpha = highRC / (highRC + step)
        let lowAlpha = step / (lowRC + step)

        var sum = 0.0
        for sample in samples {
            let input = Double(sample)
            // Two high-passes in a row keep the bass of the music out.
            highPass1 = highAlpha * (highPass1 + input - previous1)
            previous1 = input
            highPass2 = highAlpha * (highPass2 + highPass1 - previous2)
            previous2 = highPass1
            lowPass += lowAlpha * (highPass2 - lowPass)
            sum += lowPass * lowPass
        }
        let power = sum / Double(samples.count)
        // Rises quickly and falls slowly, so the bar is readable.
        let seconds = Double(samples.count) * step
        let rate = power > smoothed ? 0.05 : 0.4
        smoothed += (power - smoothed) * (1 - exp(-seconds / rate))
        return level
    }

    /// 0 at -55 dB (a quiet room) and 1 at -10 dB (a roaring crowd close to the microphone).
    public var level: Double {
        Self.level(power: smoothed)
    }

    public static func level(power: Double) -> Double {
        guard power > 1e-12 else { return 0 }
        let decibels = 10 * log10(power)
        return min(max((decibels + 55) / 45, 0), 1)
    }
}
