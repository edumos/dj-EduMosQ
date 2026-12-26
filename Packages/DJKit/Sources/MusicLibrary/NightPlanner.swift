import Analysis
import Foundation

/// One stretch of a party: the reception, the dinner, the dancing…
public struct NightBlock: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// How long it should last.
    public var minutes: Int
    /// How intense the music should be, 0 (background) … 1 (peak).
    public var energy: Double

    public init(id: UUID = UUID(), name: String, minutes: Int, energy: Double) {
        self.id = id
        self.name = name
        self.minutes = minutes
        self.energy = energy
    }
}

/// Fills the blocks of a night with tracks from the library: each block gets
/// the tracks whose intensity suits it, enough of them to last its time, and
/// in an order that mixes. No track is used twice.
public enum NightPlanner {
    public struct Candidate: Equatable, Sendable {
        public var track: SetCandidate
        /// Seconds; 0 if not known.
        public var duration: TimeInterval

        public init(track: SetCandidate, duration: TimeInterval) {
            self.track = track
            self.duration = duration
        }
    }

    /// What a track of unknown length is taken to last.
    public static let assumedSeconds = 210.0
    /// What a mix takes away from each track, roughly.
    public static let overlapSeconds = 12.0

    /// The tracks of each block, in playing order. Blocks that the library
    /// cannot fill are left short.
    public static func plan(blocks: [NightBlock], tracks: [Candidate]) -> [[UUID]] {
        guard !blocks.isEmpty, !tracks.isEmpty else { return blocks.map { _ in [] } }

        // Where each track stands among the others, 0 = calmest … 1 = most
        // intense. A track of unknown energy sits in the middle.
        let known = tracks.filter { $0.track.energy != nil }
            .sorted { ($0.track.energy ?? 0, $0.track.id.uuidString) < ($1.track.energy ?? 0, $1.track.id.uuidString) }
        var rank: [UUID: Double] = [:]
        for (index, candidate) in known.enumerated() {
            rank[candidate.track.id] = known.count > 1 ? Double(index) / Double(known.count - 1) : 0.5
        }

        // The blocks that ask for the extremes choose first: there are fewer
        // tracks that suit them.
        let turns = blocks.indices.sorted {
            let a = abs(blocks[$0].energy - 0.5), b = abs(blocks[$1].energy - 0.5)
            return a != b ? a > b : $0 < $1
        }
        var free = tracks
        var chosen = [[Candidate]](repeating: [], count: blocks.count)
        for index in turns {
            let block = blocks[index]
            let wanted = Double(max(block.minutes, 0)) * 60
            free.sort {
                let a = abs((rank[$0.track.id] ?? 0.5) - block.energy)
                let b = abs((rank[$1.track.id] ?? 0.5) - block.energy)
                return a != b ? a < b : $0.track.id.uuidString < $1.track.id.uuidString
            }
            var filled = 0.0
            while filled < wanted, !free.isEmpty {
                let next = free.removeFirst()
                chosen[index].append(next)
                filled += max((next.duration > 0 ? next.duration : assumedSeconds) - overlapSeconds, 30)
            }
        }

        // Each block in an order that mixes, following on from the last
        // track of the block before.
        var result: [[UUID]] = []
        var last: SetCandidate?
        for candidates in chosen {
            let ordered = SetPlanner.order(candidates.map(\.track), after: last)
            if let id = ordered.last { last = candidates.first { $0.track.id == id }?.track }
            result.append(ordered)
        }
        return result
    }

    /// How long a block's tracks last once mixed, in seconds.
    public static func length(of ids: [UUID], tracks: [Candidate]) -> TimeInterval {
        let durations = Dictionary(tracks.map { ($0.track.id, $0.duration) }, uniquingKeysWith: { first, _ in first })
        return ids.reduce(0) { total, id in
            let duration = durations[id] ?? 0
            return total + max((duration > 0 ? duration : assumedSeconds) - overlapSeconds, 30)
        }
    }
}
