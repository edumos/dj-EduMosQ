import Analysis
import Foundation

/// A track in the user's library.
public struct Track: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    /// Path of the audio file, relative to the library's music folder.
    public var fileName: String
    public var title: String
    public var artist: String?
    /// Zero until the track has been analysed.
    public var duration: TimeInterval
    public var dateAdded: Date
    /// Tempo, beat grid and key. `nil` until the track has been analysed.
    public var analysis: AnalysisResult?
    public var cuePoint: TimeInterval?
    /// One entry per hot cue pad; `nil` where a pad is empty.
    public var hotCues: [TimeInterval?]
    public var playCount: Int
    public var lastPlayed: Date?
    /// From the file or typed by the user. `nil` until the file has been
    /// looked at; empty when it has none.
    public var genre: String?
    /// The user's own labels, such as "boda" or "para abrir".
    public var tags: [String]

    public init(
        id: UUID = UUID(), fileName: String, title: String, artist: String? = nil,
        duration: TimeInterval = 0, dateAdded: Date = Date(), analysis: AnalysisResult? = nil,
        cuePoint: TimeInterval? = nil, hotCues: [TimeInterval?] = [], playCount: Int = 0,
        lastPlayed: Date? = nil, genre: String? = nil, tags: [String] = []
    ) {
        self.id = id
        self.fileName = fileName
        self.title = title
        self.artist = artist
        self.duration = duration
        self.dateAdded = dateAdded
        self.analysis = analysis
        self.cuePoint = cuePoint
        self.hotCues = hotCues
        self.playCount = playCount
        self.lastPlayed = lastPlayed
        self.genre = genre
        self.tags = tags
    }

    /// Libraries saved before there were genres and tags do not have them.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        fileName = try values.decode(String.self, forKey: .fileName)
        title = try values.decode(String.self, forKey: .title)
        artist = try values.decodeIfPresent(String.self, forKey: .artist)
        duration = try values.decode(TimeInterval.self, forKey: .duration)
        dateAdded = try values.decode(Date.self, forKey: .dateAdded)
        analysis = try values.decodeIfPresent(AnalysisResult.self, forKey: .analysis)
        cuePoint = try values.decodeIfPresent(TimeInterval.self, forKey: .cuePoint)
        hotCues = try values.decode([TimeInterval?].self, forKey: .hotCues)
        playCount = try values.decode(Int.self, forKey: .playCount)
        lastPlayed = try values.decodeIfPresent(Date.self, forKey: .lastPlayed)
        genre = try values.decodeIfPresent(String.self, forKey: .genre)
        tags = try values.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    public var isAnalysed: Bool { analysis != nil }
    /// A file that may carry a picture as well as sound: a music video.
    public var mayHaveVideo: Bool {
        LibraryStore.videoExtensions.contains(URL(fileURLWithPath: fileName).pathExtension.lowercased())
    }
}

/// An ordered list of tracks. A track appears at most once.
public struct Playlist: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var trackIDs: [UUID]

    public init(id: UUID = UUID(), name: String, trackIDs: [UUID] = []) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
    }
}

public enum TrackSort: String, CaseIterable, Sendable {
    case title, artist, bpm, key, dateAdded
}

/// A library track that would mix well with what is playing.
public struct Suggestion: Identifiable, Equatable, Sendable {
    public enum KeyMatch: Int, Sendable {
        /// One of the two keys is not known.
        case unknown = 0
        /// Relative major or minor, or a neighbour on the Camelot wheel.
        case compatible = 1
        case same = 2
    }

    public var track: Track
    /// How much the track's tempo must change to match, e.g. 0.03 = 3 % faster.
    public var tempoChange: Double
    public var keyMatch: KeyMatch

    public var id: UUID { track.id }
}
