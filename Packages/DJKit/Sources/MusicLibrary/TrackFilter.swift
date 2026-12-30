import Analysis
import Foundation

/// Conditions a track must meet to be listed. An empty filter lets all through.
public struct TrackFilter: Codable, Equatable, Sendable {
    /// Words to find, as typed in the search field.
    public var text: String
    public var minimumBPM: Double?
    public var maximumBPM: Double?
    /// Camelot codes, e.g. "8A". The track's key must be one of them.
    public var keys: Set<String>
    /// The track's genre must be one of these.
    public var genres: Set<String>
    /// The track must carry every one of these tags.
    public var tags: Set<String>

    public init(
        text: String = "", minimumBPM: Double? = nil, maximumBPM: Double? = nil,
        keys: Set<String> = [], genres: Set<String> = [], tags: Set<String> = []
    ) {
        self.text = text
        self.minimumBPM = minimumBPM
        self.maximumBPM = maximumBPM
        self.keys = keys
        self.genres = genres
        self.tags = tags
    }

    /// Nothing but, perhaps, words to find.
    public var hasNoConditions: Bool {
        minimumBPM == nil && maximumBPM == nil && keys.isEmpty && genres.isEmpty && tags.isEmpty
    }

    public var isEmpty: Bool {
        hasNoConditions && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether the track meets every condition. The words are not looked at here.
    public func matches(_ track: Track) -> Bool {
        if minimumBPM != nil || maximumBPM != nil {
            guard let bpm = track.analysis?.bpm else { return false }
            // The list shows tempos to one decimal; compare what is shown.
            let shown = (bpm * 10).rounded() / 10
            if let minimumBPM, shown < minimumBPM { return false }
            if let maximumBPM, shown > maximumBPM { return false }
        }
        if !keys.isEmpty {
            guard let key = track.analysis?.key, keys.contains(key.camelot) else { return false }
        }
        if !genres.isEmpty {
            guard let genre = track.genre, !genre.isEmpty else { return false }
            let wanted = Set(genres.map(Library.folded))
            guard wanted.contains(Library.folded(genre)) else { return false }
        }
        if !tags.isEmpty {
            let carried = Set(track.tags.map(Library.folded))
            guard tags.allSatisfy({ carried.contains(Library.folded($0)) }) else { return false }
        }
        return true
    }

    /// The Camelot codes that mix harmonically with `key`, itself included.
    public static func compatibleKeys(with key: MusicalKey) -> Set<String> {
        var result: Set<String> = []
        for index in 0..<24 {
            if let other = MusicalKey(analyserIndex: index), key.isCompatible(with: other) {
                result.insert(other.camelot)
            }
        }
        return result
    }

    /// A tag or genre as it is kept: trimmed, without the leading #.
    public static func cleaned(_ label: String) -> String {
        var text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("#") { text.removeFirst() }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A list that fills itself: every track that meets its filter, now and later.
public struct SmartList: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var filter: TrackFilter

    public init(id: UUID = UUID(), name: String, filter: TrackFilter) {
        self.id = id
        self.name = name
        self.filter = filter
    }
}

/// What can be searched of each track and the order the titles go in,
/// prepared once so that typing in the search field does not have to work
/// them out again for every letter: comparing titles the way people read
/// them is slow, and a search would do it thousands of times.
public struct SearchIndex: Sendable {
    private var texts: [UUID: String] = [:]
    private var artists: [UUID: String] = [:]
    /// The tracks this was prepared from.
    private var sources: [UUID: Track] = [:]
    /// Every track, in title order, and the place of each one in it.
    private var order: [UUID] = []
    private var ranks: [UUID: Int] = [:]

    public init() {}

    /// `old` is the index of the library as it was before: what has not
    /// changed is taken from it, which makes small changes cheap.
    public init(_ library: Library, reusing old: SearchIndex? = nil) {
        texts.reserveCapacity(library.tracks.count)
        sources.reserveCapacity(library.tracks.count)
        var moved: [UUID] = []
        for track in library.tracks {
            let before = old?.sources[track.id]
            if let before, before == track, let text = old?.texts[track.id] {
                texts[track.id] = text
                artists[track.id] = old?.artists[track.id]
            } else {
                texts[track.id] = Library.searchText(of: track)
                artists[track.id] = track.artist.map { Library.folded($0) }
            }
            if before?.title != track.title { moved.append(track.id) }
            sources[track.id] = track
        }

        if let old, moved.count <= 64, !old.order.isEmpty {
            // Few titles are new: each finds its place among the others.
            let leaving = Set(moved)
            order = old.order.filter { sources[$0] != nil && !leaving.contains($0) }
            for id in moved {
                var low = 0, high = order.count
                while low < high {
                    let middle = (low + high) / 2
                    if isBefore(order[middle], id) { low = middle + 1 } else { high = middle }
                }
                order.insert(id, at: low)
            }
        } else {
            order = library.tracks.map(\.id).sorted { isBefore($0, $1) }
        }
        ranks.reserveCapacity(order.count)
        for (place, id) in order.enumerated() { ranks[id] = place }
    }

    private func isBefore(_ a: UUID, _ b: UUID) -> Bool {
        guard let first = sources[a], let second = sources[b] else { return a.uuidString < b.uuidString }
        return Library.titlePrecedes(first, second)
    }

    func text(of track: Track) -> String {
        texts[track.id] ?? Library.searchText(of: track)
    }

    /// The artist without capitals or accents, for putting artists in order.
    func artist(of track: Track) -> String? {
        sources[track.id] != nil ? artists[track.id] : track.artist.map { Library.folded($0) }
    }

    /// The place of the track when all are in title order; nil for a track
    /// the index does not know.
    func titleRank(of track: Track) -> Int? {
        ranks[track.id]
    }
}
