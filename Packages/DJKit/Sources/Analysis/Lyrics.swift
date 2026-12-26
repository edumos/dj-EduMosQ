import Foundation

/// The words of a track with their times, read from an .lrc file that the
/// user keeps next to the music.
public struct Lyrics: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        /// Seconds into the track at which the line starts.
        public var time: TimeInterval
        /// Empty for a pause between verses.
        public var text: String

        public init(time: TimeInterval, text: String) {
            self.time = time
            self.text = text
        }
    }

    /// What to show at one instant.
    public struct Moment: Equatable, Sendable {
        public var current: String
        public var next: String?
        /// How far through the current line the music is, 0…1.
        public var progress: Double
        /// Seconds of the track until the line ends.
        public var remaining: TimeInterval
    }

    /// In order of time.
    public var lines: [Line]

    /// A line with nothing after it stays this long.
    public static let lastLineSeconds = 6.0
    public static let maximumLines = 2_000
    public static let maximumLineLength = 140

    public init(lines: [Line]) {
        self.lines = lines.sorted { $0.time < $1.time }
    }

    /// Reads the text of an .lrc file. `nil` if it has no timed lines.
    public init?(lrc: String) {
        var parsed: [Line] = []
        var offset = 0.0
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            var times: [TimeInterval] = []
            // One line may carry several times: [00:12.30][01:40.00]words
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let time = Self.seconds(tag) {
                    times.append(time)
                } else if tag.lowercased().hasPrefix("offset:"),
                          let shift = Double(tag.dropFirst("offset:".count).trimmingCharacters(in: .whitespaces)) {
                    // Milliseconds; a positive value makes the words come earlier.
                    offset = shift / 1_000
                } else if times.isEmpty {
                    // Some other tag (artist, title…): not a lyric line.
                    rest = ""
                    break
                }
                rest = rest[rest.index(after: close)...]
            }
            guard !times.isEmpty else { continue }
            let text = String(Self.withoutWordTimes(rest).trimmingCharacters(in: .whitespaces)
                .prefix(Self.maximumLineLength))
            for time in times { parsed.append(Line(time: time, text: text)) }
            if parsed.count >= Self.maximumLines { break }
        }
        guard parsed.contains(where: { !$0.text.isEmpty }) else { return nil }
        self.init(lines: parsed.map { Line(time: max($0.time - offset, 0), text: $0.text) })
    }

    /// "mm:ss", "mm:ss.xx" or "hh:mm:ss.xx" as seconds.
    static func seconds(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            guard let value = Double(part), value >= 0, value.isFinite,
                  isLast || part.allSatisfy(\.isNumber), !part.isEmpty
            else { return nil }
            total = total * 60 + value
        }
        return total
    }

    /// Drops the per-word times some files carry: <00:12.30>
    private static func withoutWordTimes(_ text: Substring) -> String {
        var result = ""
        var inside = false
        for character in text {
            if character == "<" {
                inside = true
            } else if character == ">", inside {
                inside = false
            } else if !inside {
                result.append(character)
            }
        }
        return result
    }

    /// The line being sung at `time`, if any.
    public func moment(at time: TimeInterval) -> Moment? {
        guard let index = lines.lastIndex(where: { $0.time <= time }) else { return nil }
        let line = lines[index]
        guard !line.text.isEmpty else { return nil }
        let following = index + 1 < lines.count ? lines[index + 1] : nil
        let end = following?.time ?? line.time + Self.lastLineSeconds
        guard time < end, end > line.time else { return nil }
        // The next line with words, skipping pauses.
        let next = lines[(index + 1)...].first { !$0.text.isEmpty }?.text
        return Moment(current: line.text, next: next, progress: (time - line.time) / (end - line.time), remaining: end - time)
    }
}
