import Foundation

/// Summary of a track for drawing: for each column of time, the peak level
/// (0…255, linear) of the low, mid and high frequency bands.
public struct WaveformData: Equatable, Sendable {
    public let columnsPerSecond: Double
    public let low: [UInt8]
    public let mid: [UInt8]
    public let high: [UInt8]

    public var columnCount: Int { low.count }

    public init(columnsPerSecond: Double, low: [UInt8], mid: [UInt8], high: [UInt8]) {
        precondition(low.count == mid.count && mid.count == high.count)
        self.columnsPerSecond = columnsPerSecond
        self.low = low
        self.mid = mid
        self.high = high
    }

    /// From the analyser's layout: three bytes per column, in low, mid, high order.
    public init(columnsPerSecond: Double, interleaved: UnsafeBufferPointer<UInt8>) {
        let count = interleaved.count / 3
        var low = [UInt8](repeating: 0, count: count)
        var mid = low
        var high = low
        for column in 0..<count {
            low[column] = interleaved[column * 3]
            mid[column] = interleaved[column * 3 + 1]
            high[column] = interleaved[column * 3 + 2]
        }
        self.init(columnsPerSecond: columnsPerSecond, low: low, mid: mid, high: high)
    }

    /// A coarser copy with at most `maximumColumns` columns, each keeping the
    /// peak of the columns it replaces. For drawing a whole track in a small space.
    public func reduced(toAtMost maximumColumns: Int) -> WaveformData {
        guard maximumColumns > 0, columnCount > maximumColumns else { return self }
        let group = Int((Double(columnCount) / Double(maximumColumns)).rounded(.up))
        let count = (columnCount + group - 1) / group

        func pooled(_ source: [UInt8]) -> [UInt8] {
            (0..<count).map { index in
                let start = index * group
                return source[start..<min(start + group, source.count)].max() ?? 0
            }
        }
        return WaveformData(
            columnsPerSecond: columnsPerSecond / Double(group),
            low: pooled(low), mid: pooled(mid), high: pooled(high)
        )
    }
}
