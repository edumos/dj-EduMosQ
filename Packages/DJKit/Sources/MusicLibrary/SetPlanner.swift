import Analysis
import Foundation

/// What the set planner needs to know about a track.
public struct SetCandidate: Equatable, Sendable {
    public var id: UUID
    public var bpm: Double?
    public var key: MusicalKey?
    /// Overall intensity, 0…1. `nil` if not known.
    public var energy: Double?

    public init(id: UUID, bpm: Double?, key: MusicalKey?, energy: Double?) {
        self.id = id
        self.bpm = bpm
        self.key = key
        self.energy = energy
    }
}

/// Puts a list of tracks in the order a DJ would play them: neighbours close
/// in tempo and compatible in key, and the energy of the whole set rising to
/// a high point before easing off at the end.
public enum SetPlanner {
    /// How badly two tracks fit one after the other: 0 is a perfect match.
    public static func transitionCost(from: SetCandidate, to: SetCandidate) -> Double {
        var cost = 0.0

        if let change = TransitionPlanner.tempoChange(from: from.bpm, to: to.bpm) {
            // 4 % apart costs 1; the cost grows fast beyond what can be matched.
            let steps = abs(change) / 0.04
            cost += min(steps * steps, 6)
        } else {
            cost += 1.5
        }

        if let a = from.key, let b = to.key {
            if a == b {
                cost += 0
            } else if a.isCompatible(with: b) {
                cost += 0.2
            } else {
                cost += 1
            }
        } else {
            cost += 0.6
        }
        return cost
    }

    /// Where the energy of the set should be at `fraction` (0…1) of the way
    /// through, as a rank among its tracks: 0 = the calmest, 1 = the most intense.
    public static func targetEnergy(at fraction: Double) -> Double {
        let t = min(max(fraction, 0), 1)
        // Start below the middle, peak three quarters of the way, ease off.
        if t < 0.75 { return 0.25 + (1.0 - 0.25) * t / 0.75 }
        return 1.0 - 0.4 * (t - 0.75) / 0.25
    }

    /// The tracks in playing order. Pass `after` when a track is already
    /// playing: the set then follows on from it. The result is always the
    /// same for the same input.
    public static func order(_ tracks: [SetCandidate], after playing: SetCandidate? = nil) -> [UUID] {
        guard tracks.count > 1 else { return tracks.map(\.id) }
        let count = tracks.count

        // Energy as a rank within this set, so quiet and loud collections
        // both use the whole arc.
        let known = tracks.compactMap(\.energy).sorted()
        func rank(_ track: SetCandidate) -> Double {
            guard let energy = track.energy, known.count > 1 else { return 0.5 }
            let below = known.firstIndex(where: { $0 >= energy }) ?? known.count - 1
            return Double(below) / Double(known.count - 1)
        }
        let ranks = tracks.map(rank)

        // Cost of track `a` in slot `s`, and of `b` right after `a`.
        let targets: [Double] = (0..<count).map { targetEnergy(at: Double($0) / Double(count - 1)) }
        func slotCost(_ track: Int, _ slot: Int) -> Double {
            let difference = ranks[track] - targets[slot]
            return 2 * difference * difference
        }
        var pairCosts = [Double](repeating: 0, count: count * count)
        for a in 0..<count {
            for b in 0..<count where a != b {
                pairCosts[a * count + b] = transitionCost(from: tracks[a], to: tracks[b])
            }
        }
        let leadCosts = tracks.map { track in playing.map { transitionCost(from: $0, to: track) } ?? 0 }

        // Start from the order that follows the energy arc exactly: the
        // calmest track in the slot that asks for the least, and so on.
        let byEnergy: [Int] = (0..<count).sorted { first, second in
            ranks[first] != ranks[second] ? ranks[first] < ranks[second] : first < second
        }
        let slotsByTarget: [Int] = (0..<count).sorted { first, second in
            targets[first] != targets[second] ? targets[first] < targets[second] : first < second
        }
        var order = [Int](repeating: 0, count: count)
        for (position, slot) in slotsByTarget.enumerated() {
            order[slot] = byEnergy[position]
        }

        // Cost of everything that touches the given slots.
        func cost(around slots: [Int]) -> Double {
            var total = 0.0
            var edges = Set<Int>()
            for slot in slots {
                total += slotCost(order[slot], slot)
                edges.insert(slot)
                if slot + 1 < count { edges.insert(slot + 1) }
            }
            for edge in edges {
                total += edge == 0 ? leadCosts[order[0]] : pairCosts[order[edge - 1] * count + order[edge]]
            }
            return total
        }

        // Swap pairs of tracks while that makes the set better.
        var improved = true
        var passes = 0
        while improved, passes < 30 {
            improved = false
            passes += 1
            for first in 0..<(count - 1) {
                for second in (first + 1)..<count {
                    let before = cost(around: [first, second])
                    order.swapAt(first, second)
                    if cost(around: [first, second]) < before - 1e-9 {
                        improved = true
                    } else {
                        order.swapAt(first, second)
                    }
                }
            }
        }
        return order.map { tracks[$0].id }
    }
}
