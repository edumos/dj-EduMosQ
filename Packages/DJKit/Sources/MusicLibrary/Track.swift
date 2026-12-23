import Foundation

/// A track in the user's library. Persistence arrives in Phase 4.
public struct Track: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var fileURL: URL
    public var title: String
    public var artist: String?
    public var duration: TimeInterval

    public init(id: UUID = UUID(), fileURL: URL, title: String, artist: String? = nil, duration: TimeInterval) {
        self.id = id
        self.fileURL = fileURL
        self.title = title
        self.artist = artist
        self.duration = duration
    }
}
