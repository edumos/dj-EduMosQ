import Analysis
import Foundation

/// Chooses the tracks of a set that was asked for in words, and puts them in
/// playing order: the right tempo, genre and tags, the energy moving the way
/// that was asked, and each track mixing well into the next.
public enum SetBuilder {
    public struct Candidate: Equatable, Sendable {
        public var track: SetCandidate
        /// Seconds; 0 if not known.
        public var duration: TimeInterval
        public var genre: String?
        public var tags: [String]
        public var artist: String?
        /// Tracks that have not been analysed cannot be placed in a set.
        public var isAnalysed: Bool

        public init(
            track: SetCandidate, duration: TimeInterval, genre: String? = nil, tags: [String] = [],
            artist: String? = nil, isAnalysed: Bool = true
        ) {
            self.track = track
            self.duration = duration
            self.genre = genre
            self.tags = tags
            self.artist = artist
            self.isAnalysed = isAnalysed
        }
    }

    /// Something the person should know about the proposal.
    public enum Note: Equatable, Sendable {
        /// The library has fewer tracks that fit than were asked for.
        case fewer(found: Int, wanted: Int)
        /// Tracks that fit but were left out because they are not analysed yet.
        case notAnalysed(Int)
        /// Two neighbours too far apart in tempo to be beat-matched.
        case tempoJump(from: UUID, to: UUID)
    }

    public struct Proposal: Equatable, Sendable {
        /// The tracks in playing order.
        public var ids: [UUID]
        /// How long the set lasts once mixed.
        public var seconds: TimeInterval
        /// How many tracks of the library fit what was asked.
        public var matching: Int
        public var notes: [Note]
    }

    /// Tracks in a set when no number was asked for.
    public static let usualCount = 12

    /// Whether the track meets the conditions of the request.
    public static func fits(_ candidate: Candidate, _ request: SetRequest) -> Bool {
        if request.minimumBPM != nil || request.maximumBPM != nil {
            guard let bpm = candidate.track.bpm else { return false }
            let shown = (bpm * 10).rounded() / 10
            if let minimum = request.minimumBPM, shown < minimum { return false }
            if let maximum = request.maximumBPM, shown > maximum { return false }
        }
        let genre = Library.folded(candidate.genre ?? "")
        if !request.genres.isEmpty {
            guard request.genres.contains(where: { Library.folded($0) == genre }) else { return false }
        } else if !request.missingGenres.isEmpty {
            // Every genre asked for is one the library does not have.
            return false
        }
        if request.excludedGenres.contains(where: { Library.folded($0) == genre }) { return false }
        if !request.tags.isEmpty {
            let carried = Set(candidate.tags.map(Library.folded))
            guard request.tags.contains(where: { carried.contains(Library.folded($0)) }) else { return false }
        } else if !request.missingTags.isEmpty {
            return false
        }
        return true
    }

    /// How long a track sounds in the set, in seconds.
    public static func playSeconds(of duration: TimeInterval, limit: Double?) -> TimeInterval {
        let whole = max((duration > 0 ? duration : NightPlanner.assumedSeconds) - NightPlanner.overlapSeconds, 30)
        return min(whole, limit ?? whole)
    }

    /// The proposal for `request`. `variation` other than 0 gives a different
    /// proposal for the same request, always the same for the same number.
    public static func build(_ request: SetRequest, from candidates: [Candidate], variation: Int = 0) -> Proposal {
        let fitting = candidates.filter { fits($0, request) }
        let pool = fitting.filter(\.isAnalysed)
        var notes: [Note] = []
        let left = fitting.count - pool.count
        if left > 0 { notes.append(.notAnalysed(left)) }
        guard !pool.isEmpty else {
            return Proposal(ids: [], seconds: 0, matching: 0, notes: notes)
        }

        // How many tracks.
        var wanted = max(request.count ?? usualCount, 1)
        if request.count == nil, let minutes = request.totalMinutes {
            let each = pool.reduce(0) { $0 + playSeconds(of: $1.duration, limit: request.secondsPerTrack) }
                / Double(pool.count)
            wanted = max(Int((minutes * 60 / max(each, 20)).rounded(.up)), 1)
        }

        // Calmest first. A track of unknown energy sits in the middle.
        let known = pool.compactMap(\.track.energy).sorted()
        let middle = known.isEmpty ? 0.5 : known[known.count / 2]
        func energy(_ candidate: Candidate) -> Double { candidate.track.energy ?? middle }
        let sorted = pool.sorted {
            (energy($0), $0.track.id.uuidString) < (energy($1), $1.track.id.uuidString)
        }
        func jitter(_ candidate: Candidate) -> Double {
            variation == 0 ? 0 : 0.6 * noise(candidate.track.id, variation)
        }

        let shape = request.shape ?? (request.level == nil ? .arc : .steady)
        var chosen: [Candidate]
        switch shape {
        case .rising, .falling:
            chosen = sorted.count <= wanted ? sorted : ramp(sorted, count: wanted, jitter: jitter)
            if shape == .falling { chosen.reverse() }

        case .steady:
            let level = min(max(request.level ?? 0.5, 0), 1)
            let target = energy(sorted[Int((Double(sorted.count - 1) * level).rounded())])
            chosen = plateau(sorted, count: wanted, target: target, energy: energy, jitter: jitter)

        case .arc:
            var picked = sorted
            if sorted.count > wanted {
                // One from each stretch of the range, so the set has calm and
                // intense tracks to build its arc with.
                picked = (0..<wanted).map { slot in
                    let start = slot * sorted.count / wanted
                    let size = (slot + 1) * sorted.count / wanted - start
                    return sorted[start + (size / 2 + abs(variation)) % size]
                }
            }
            let order = SetPlanner.order(picked.map(\.track))
            chosen = order.compactMap { id in picked.first { $0.track.id == id } }
        }

        for (first, second) in zip(chosen, chosen.dropFirst()) {
            if let change = TransitionPlanner.tempoChange(from: first.track.bpm, to: second.track.bpm),
               abs(change) > TransitionPlanner.largestTempoChange {
                notes.append(.tempoJump(from: first.track.id, to: second.track.id))
                break
            }
        }
        if chosen.count < wanted { notes.insert(.fewer(found: chosen.count, wanted: wanted), at: 0) }
        return Proposal(
            ids: chosen.map(\.track.id),
            seconds: chosen.reduce(0) { $0 + playSeconds(of: $1.duration, limit: request.secondsPerTrack) },
            matching: fitting.count,
            notes: notes
        )
    }

    // MARK: - Choosing

    /// How badly `next` follows `previous` in a set whose energy rises.
    static func link(_ previous: Candidate, _ next: Candidate) -> Double {
        var cost = SetPlanner.transitionCost(from: previous.track, to: next.track)
        // The tempo should not drop while the energy climbs.
        if let change = TransitionPlanner.tempoChange(from: previous.track.bpm, to: next.track.bpm), change > 0.005 {
            cost += min(change / 0.02, 3) * 0.5
        }
        // Not the same artist twice in a row.
        if let first = previous.artist, let second = next.artist, !first.isEmpty,
           Library.folded(first) == Library.folded(second) {
            cost += 0.8
        }
        return cost
    }

    /// `count` tracks from calm to intense: one from each stretch of the
    /// energy range, chosen so that every one mixes well into the next.
    /// `sorted` must hold more than `count` tracks, the calmest first.
    private static func ramp(_ sorted: [Candidate], count: Int, jitter: (Candidate) -> Double) -> [Candidate] {
        let total = sorted.count
        var stretches: [[Candidate]] = []
        for slot in 0..<count {
            let slice = Array(sorted[(slot * total / count)..<((slot + 1) * total / count)])
            // Enough to choose from without the work growing with the library.
            let step = max((slice.count + 119) / 120, 1)
            stretches.append(stride(from: 0, to: slice.count, by: step).map { slice[$0] })
        }

        // The cheapest chain through the stretches.
        var costs: [[Double]] = [stretches[0].map(jitter)]
        var origins: [[Int]] = [stretches[0].map { _ in 0 }]
        for slot in 1..<max(count, 1) {
            var row: [Double] = []
            var from: [Int] = []
            for candidate in stretches[slot] {
                var best = Double.infinity
                var bestIndex = 0
                for (index, previous) in stretches[slot - 1].enumerated() {
                    let cost = costs[slot - 1][index] + link(previous, candidate)
                    if cost < best {
                        best = cost
                        bestIndex = index
                    }
                }
                row.append(best + jitter(candidate))
                from.append(bestIndex)
            }
            costs.append(row)
            origins.append(from)
        }
        let last = costs[count - 1]
        var index = last.indices.min { last[$0] < last[$1] } ?? 0
        var chain: [Candidate] = []
        for slot in stride(from: count - 1, through: 0, by: -1) {
            chain.append(stretches[slot][index])
            index = origins[slot][index]
        }
        return chain.reversed()
    }

    /// `count` tracks of about the same energy, each mixing into the next.
    private static func plateau(
        _ sorted: [Candidate], count: Int, target: Double, energy: (Candidate) -> Double,
        jitter: (Candidate) -> Double
    ) -> [Candidate] {
        // The nearest to the level asked for, with some to spare to choose from.
        let size = min(sorted.count, max(count * 3, count + 6))
        var window = Array(sorted.sorted {
            (abs(energy($0) - target), $0.track.id.uuidString) < (abs(energy($1) - target), $1.track.id.uuidString)
        }.prefix(size))
        guard window.count > count else {
            return window.sorted {
                ($0.track.bpm ?? .infinity, $0.track.id.uuidString) < ($1.track.bpm ?? .infinity, $1.track.id.uuidString)
            }
        }
        let spread = max(window.map { abs(energy($0) - target) }.max() ?? 0, 1e-6)

        // Start with the slowest and always take what follows best.
        let first = window.indices.min {
            (window[$0].track.bpm ?? .infinity, window[$0].track.id.uuidString)
                < (window[$1].track.bpm ?? .infinity, window[$1].track.id.uuidString)
        } ?? 0
        var chain = [window.remove(at: first)]
        while chain.count < count, let previous = chain.last, !window.isEmpty {
            var best = Double.infinity
            var bestIndex = 0
            for (index, candidate) in window.enumerated() {
                let cost = link(previous, candidate) + abs(energy(candidate) - target) / spread + jitter(candidate)
                if cost < best {
                    best = cost
                    bestIndex = index
                }
            }
            chain.append(window.remove(at: bestIndex))
        }
        return chain
    }

    /// A number 0…1 that depends only on the track and the variation.
    static func noise(_ id: UUID, _ variation: Int) -> Double {
        var state = UInt64(truncatingIfNeeded: variation) &* 0x9E37_79B9_7F4A_7C15
        withUnsafeBytes(of: id.uuid) { bytes in
            for byte in bytes { state = (state ^ UInt64(byte)) &* 0x100_0000_01B3 }
        }
        return Double((state >> 24) % 10_000) / 10_000
    }
}
