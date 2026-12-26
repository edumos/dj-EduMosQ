import Foundation

/// Everything the app knows that is not music: the library with its
/// playlists and cues, the recorded sessions and the settings, in one file
/// that can be kept somewhere safe and brought back on another device. The
/// audio files are not part of it.
public struct Backup: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var created: Date
    /// The version of the app that made it.
    public var app: String?
    public var library: Library
    public var sessions: [MixSession]
    /// Saved settings by name, each one as a property list.
    public var settings: [String: Data]

    public init(
        created: Date, app: String? = nil, library: Library, sessions: [MixSession] = [],
        settings: [String: Data] = [:]
    ) {
        version = Self.currentVersion
        self.created = created
        self.app = app
        self.library = library
        self.sessions = sessions
        self.settings = settings
    }

    public enum ReadError: Error, Equatable {
        /// Not a backup of this app.
        case notABackup
        /// Made by a later version of the app than this one.
        case tooNew(Int)
    }

    private struct Header: Decodable {
        var version: Int
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> Backup {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw ReadError.notABackup }
        guard header.version <= currentVersion else { throw ReadError.tooNew(header.version) }
        do {
            return try decoder.decode(Backup.self, from: data)
        } catch {
            throw ReadError.notABackup
        }
    }

    // MARK: - Settings

    /// Packs the values saved under `keys`; names with nothing saved are left out.
    public static func settings(from defaults: UserDefaults, keys: [String]) -> [String: Data] {
        var result: [String: Data] = [:]
        for key in keys {
            guard let value = defaults.object(forKey: key),
                  let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
            else { continue }
            result[key] = data
        }
        return result
    }

    /// Puts the settings back. Only names in `keys` are accepted, so a file
    /// from somewhere else cannot write anything it likes.
    public func restoreSettings(to defaults: UserDefaults, keys: [String]) {
        for key in keys {
            guard let data = settings[key],
                  let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            else { continue }
            defaults.set(value, forKey: key)
        }
    }
}
