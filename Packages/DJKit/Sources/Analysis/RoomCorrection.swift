import Foundation

/// Turns a measurement of pink noise in a room into an equaliser curve that
/// evens the room out.
public enum RoomCorrection {
    /// A band must stand this far above the room's own noise to be trusted.
    public static let minimumSignalToNoise = 6.0
    public static let maximumCut: Float = -9
    public static let maximumBoost: Float = 6
    /// Small loudspeakers cannot give more at the extremes however hard they
    /// are pushed, so those bands are boosted less.
    public static let maximumEdgeBoost: Float = 3

    /// - Parameters:
    ///   - signal: level of each octave band while the noise played, in dB,
    ///     from the lowest band up.
    ///   - floor: the same with the room quiet.
    /// - Returns: gain per band in dB, in half-decibel steps, or nil if the
    ///   noise was too quiet against the room to measure anything.
    public static func curve(signal: [Double], floor: [Double]) -> [Float]? {
        guard signal.count == floor.count, signal.count >= 5 else { return nil }
        let usable = zip(signal, floor).map { $0 - $1 >= minimumSignalToNoise }

        // The middle of the range sets the level the rest is compared with.
        let middle = (2..<(signal.count - 1)).filter { usable[$0] }
        guard middle.count >= 3 else { return nil }
        let reference = middle.map { signal[$0] }.reduce(0, +) / Double(middle.count)

        return signal.indices.map { band in
            guard usable[band] else { return 0 }
            let isEdge = band < 2 || band == signal.count - 1
            let boost = isEdge ? maximumEdgeBoost : maximumBoost
            let gain = min(max(Float(reference - signal[band]), maximumCut), boost)
            return (gain * 2).rounded() / 2
        }
    }
}
