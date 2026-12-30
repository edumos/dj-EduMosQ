import Analysis
import Foundation

/// The user's tracks and playlists. A plain value: change it, then hand it to
/// `LibraryStore` to save.
public struct Library: Codable, Equatable, Sendable {
    public private(set) var tracks: [Track] = []
    public private(set) var playlists: [Playlist] = []
    public private(set) var smartLists: [SmartList] = []

    public init() {}

    /// Libraries saved before there were smart lists do not have them.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tracks = try values.decode([Track].self, forKey: .tracks)
        playlists = try values.decode([Playlist].self, forKey: .playlists)
        smartLists = try values.decodeIfPresent([SmartList].self, forKey: .smartLists) ?? []
    }

    // MARK: - Tracks

    public func track(_ id: UUID) -> Track? {
        tracks.first { $0.id == id }
    }

    public func track(fileName: String) -> Track? {
        tracks.first { $0.fileName == fileName }
    }

    public mutating func add(_ track: Track) {
        guard self.track(track.id) == nil else { return }
        tracks.append(track)
    }

    /// Returns false if there is no such track.
    @discardableResult
    public mutating func update(_ id: UUID, _ change: (inout Track) -> Void) -> Bool {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return false }
        change(&tracks[index])
        tracks[index].id = id
        return true
    }

    /// Removes the track from the library and from every playlist.
    @discardableResult
    public mutating func removeTrack(_ id: UUID) -> Track? {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return nil }
        for playlist in playlists.indices {
            playlists[playlist].trackIDs.removeAll { $0 == id }
        }
        return tracks.remove(at: index)
    }

    // MARK: - Playlists

    public func playlist(_ id: UUID) -> Playlist? {
        playlists.first { $0.id == id }
    }

    @discardableResult
    public mutating func createPlaylist(name: String) -> Playlist {
        let playlist = Playlist(name: Self.cleaned(name))
        playlists.append(playlist)
        return playlist
    }

    public mutating func renamePlaylist(_ id: UUID, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = Self.cleaned(name)
    }

    public mutating func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
    }

    /// Appends the track unless the playlist already has it.
    public mutating func addTrack(_ trackID: UUID, toPlaylist id: UUID) {
        guard track(trackID) != nil,
              let index = playlists.firstIndex(where: { $0.id == id }),
              !playlists[index].trackIDs.contains(trackID)
        else { return }
        playlists[index].trackIDs.append(trackID)
    }

    public mutating func removeTrack(_ trackID: UUID, fromPlaylist id: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].trackIDs.removeAll { $0 == trackID }
    }

    /// Reorders a playlist: the tracks at `offsets` move so that they sit just
    /// before what is now at `destination` (the convention of SwiftUI's `onMove`).
    public mutating func moveTracks(inPlaylist id: UUID, fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        let ids = playlists[index].trackIDs
        let valid = offsets.filter { ids.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let moving = valid.map { ids[$0] }
        let skipped = Set(valid)

        var result: [UUID] = []
        result.reserveCapacity(ids.count)
        for (position, trackID) in ids.enumerated() {
            if position == destination { result.append(contentsOf: moving) }
            if !skipped.contains(position) { result.append(trackID) }
        }
        if destination >= ids.count || destination < 0 { result.append(contentsOf: moving) }
        playlists[index].trackIDs = result
    }

    /// The playlist's tracks in its order.
    public func tracks(inPlaylist id: UUID) -> [Track] {
        guard let playlist = playlist(id) else { return [] }
        let byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return playlist.trackIDs.compactMap { byID[$0] }
    }

    private static func cleaned(_ name: String, or fallback: String = "Playlist") -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    // MARK: - Genres, tags and smart lists

    /// Sets the genre and the tags of a track. Tags lose their #, blanks and repeats.
    public mutating func label(_ id: UUID, genre: String, tags: [String]) {
        update(id) { track in
            track.genre = TrackFilter.cleaned(genre)
            track.tags = Self.distinct(tags.map(TrackFilter.cleaned))
        }
    }

    /// Every genre in the library, in alphabetical order.
    public var genres: [String] {
        Self.distinct(tracks.compactMap(\.genre)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Every tag in use, in alphabetical order.
    public var tags: [String] {
        Self.distinct(tracks.flatMap(\.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Without blanks, and without what differs only in case or accents.
    private static func distinct(_ labels: [String]) -> [String] {
        var seen: Set<String> = []
        return labels.filter { !$0.isEmpty && seen.insert(folded($0)).inserted }
    }

    public func smartList(_ id: UUID) -> SmartList? {
        smartLists.first { $0.id == id }
    }

    @discardableResult
    public mutating func createSmartList(name: String, filter: TrackFilter) -> SmartList {
        let list = SmartList(name: Self.cleaned(name, or: "Lista"), filter: filter)
        smartLists.append(list)
        return list
    }

    public mutating func deleteSmartList(_ id: UUID) {
        smartLists.removeAll { $0.id == id }
    }

    // MARK: - Search and sort

    /// Tracks from `candidates` (the whole library by default) that meet
    /// `filter` and contain every word of `query` in their title, artist,
    /// genre, tags, key or tempo, ignoring case and accents. In the query,
    /// "120-128" asks for a tempo between those two and "#boda" for that tag.
    /// `sort: nil` keeps the order of `candidates`.
    public func search(
        _ query: String, in candidates: [Track]? = nil, sort: TrackSort?,
        filter: TrackFilter = TrackFilter(), index: SearchIndex? = nil
    ) -> [Track] {
        var filter = filter
        var words: [String] = []
        for word in Self.folded(query).split(whereSeparator: \.isWhitespace) {
            if let range = Self.tempoRange(word) {
                filter.minimumBPM = max(filter.minimumBPM ?? range.lowerBound, range.lowerBound)
                filter.maximumBPM = min(filter.maximumBPM ?? range.upperBound, range.upperBound)
            } else {
                // "#bo" finds every tag that starts like it: tags are kept with their #.
                words.append(String(word))
            }
        }
        var result = candidates ?? tracks
        if !filter.hasNoConditions {
            result = result.filter(filter.matches)
        }
        if !words.isEmpty {
            result = result.filter { track in
                let haystack = index?.text(of: track) ?? Self.searchText(of: track)
                return words.allSatisfy { haystack.contains($0) }
            }
        }
        guard let sort else { return result }
        return result.sorted { Self.precedes($0, $1, by: sort, index: index) }
    }

    /// "120-128" as a range of tempos; `nil` for anything else.
    private static func tempoRange(_ word: Substring) -> ClosedRange<Double>? {
        let ends = word.split(separator: "-", omittingEmptySubsequences: false)
        guard ends.count == 2, let low = Double(ends[0]), let high = Double(ends[1]),
              low >= 30, high <= 300, low <= high
        else { return nil }
        return low...high
    }

    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func searchText(of track: Track) -> String {
        var parts = [track.title, track.artist ?? "", track.genre ?? ""]
        parts += track.tags.map { "#" + $0 }
        if let key = track.analysis?.key { parts += [key.camelot, key.name] }
        if let bpm = track.analysis?.bpm { parts.append(String(Int(bpm.rounded()))) }
        return folded(parts.joined(separator: " "))
    }

    /// Title order as people read it ("Tema 2" before "Tema 10"); tracks
    /// with the same title keep a fixed order.
    static func titlePrecedes(_ a: Track, _ b: Track) -> Bool {
        let order = a.title.localizedStandardCompare(b.title)
        return order == .orderedSame ? a.id.uuidString < b.id.uuidString : order == .orderedAscending
    }

    private static func precedes(_ a: Track, _ b: Track, by sort: TrackSort, index: SearchIndex?) -> Bool {
        func byTitle() -> Bool {
            if let index, let first = index.titleRank(of: a), let second = index.titleRank(of: b) {
                return first < second
            }
            return titlePrecedes(a, b)
        }
        // Tracks without the value go last.
        func compare<Value: Comparable>(_ x: Value?, _ y: Value?) -> Bool {
            switch (x, y) {
            case let (x?, y?): return x == y ? byTitle() : x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return byTitle()
            }
        }

        switch sort {
        case .title:
            return byTitle()
        case .artist:
            func artist(_ track: Track) -> String? {
                if let index { return index.artist(of: track) }
                return track.artist.map { folded($0) }
            }
            return compare(artist(a), artist(b))
        case .bpm:
            return compare(a.analysis?.bpm, b.analysis?.bpm)
        case .key:
            func rank(_ track: Track) -> Int? {
                track.analysis?.key.map { $0.camelotNumber * 2 + ($0.isMinor ? 0 : 1) }
            }
            return compare(rank(a), rank(b))
        case .dateAdded:
            return a.dateAdded == b.dateAdded ? byTitle() : a.dateAdded > b.dateAdded
        }
    }

    // MARK: - Suggestions

    /// Tracks that would mix with something playing at `bpm` in `key`: tempo
    /// within `maximumTempoChange` (matching at half or double time counts)
    /// and no key clash. Best key match first, then the smallest tempo change.
    public func suggestions(
        bpm: Double, key: MusicalKey?, excluding excluded: Set<UUID> = [],
        maximumTempoChange: Double = 0.08, limit: Int = 50
    ) -> [Suggestion] {
        guard bpm > 0 else { return [] }
        var result: [Suggestion] = []
        for track in tracks where !excluded.contains(track.id) {
            guard let trackBPM = track.analysis?.bpm, trackBPM > 0 else { continue }
            var ratio = bpm / trackBPM
            while ratio > 1.42 { ratio /= 2 }
            while ratio < 0.71 { ratio *= 2 }
            guard abs(ratio - 1) <= maximumTempoChange else { continue }

            let match: Suggestion.KeyMatch
            if let key, let trackKey = track.analysis?.key {
                if key == trackKey {
                    match = .same
                } else if key.isCompatible(with: trackKey) {
                    match = .compatible
                } else {
                    continue
                }
            } else {
                match = .unknown
            }
            result.append(Suggestion(track: track, tempoChange: ratio - 1, keyMatch: match))
        }
        result.sort { a, b in
            if a.keyMatch != b.keyMatch { return a.keyMatch.rawValue > b.keyMatch.rawValue }
            if abs(a.tempoChange) != abs(b.tempoChange) { return abs(a.tempoChange) < abs(b.tempoChange) }
            return a.track.title.localizedStandardCompare(b.track.title) == .orderedAscending
        }
        return Array(result.prefix(max(limit, 0)))
    }
}
