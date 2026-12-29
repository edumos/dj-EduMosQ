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

/// What can be searched of each track, prepared once so that typing in the
/// search field does not have to prepare it again for every letter.
public struct SearchIndex: Sendable {
    private var texts: [UUID: String] = [:]

    public init() {}

    public init(_ library: Library) {
        texts.reserveCapacity(library.tracks.count)
        for track in library.tracks {
            texts[track.id] = Library.searchText(of: track)
        }
    }

    func text(of track: Track) -> String {
        texts[track.id] ?? Library.searchText(of: track)
    }
}
