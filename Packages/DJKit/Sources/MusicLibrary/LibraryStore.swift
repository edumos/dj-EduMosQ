import Analysis
import Foundation

/// Where the library lives on disk: the audio files, the catalogue (one JSON
/// file) and the cached waveforms.
public struct LibraryStore: Sendable {
    /// Audio files. On iOS this is the app's Documents folder, which the Files
    /// app shows, so tracks can also be dropped in from outside.
    public let musicDirectory: URL
    /// Holds `library.json`.
    public let dataDirectory: URL
    /// Waveforms. The system may empty it; they are rebuilt by analysing again.
    public let cacheDirectory: URL

    public static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "aif", "aiff", "aifc", "flac", "caf", "mp4", "m4v", "mov",
    ]
    /// The ones that may carry a picture as well: music videos.
    public static let videoExtensions: Set<String> = ["mp4", "m4v", "mov"]

    /// Top-level folders of the music folder that are not part of the library.
    public let excludedFolders: Set<String>

    public init(
        musicDirectory: URL, dataDirectory: URL, cacheDirectory: URL, excludedFolders: Set<String> = []
    ) {
        self.excludedFolders = excludedFolders
        self.musicDirectory = musicDirectory
        self.dataDirectory = dataDirectory
        self.cacheDirectory = cacheDirectory
    }

    /// The store in the app's own folders.
    public static func standard(excludedFolders: Set<String> = []) -> LibraryStore {
        let manager = FileManager.default
        func directory(_ kind: FileManager.SearchPathDirectory) -> URL {
            manager.urls(for: kind, in: .userDomainMask).first ?? manager.temporaryDirectory
        }
        return LibraryStore(
            musicDirectory: directory(.documentDirectory),
            dataDirectory: directory(.applicationSupportDirectory).appendingPathComponent("Library", isDirectory: true),
            cacheDirectory: directory(.cachesDirectory).appendingPathComponent("Waveforms", isDirectory: true),
            excludedFolders: excludedFolders
        )
    }

    // MARK: - Catalogue

    private struct File: Codable {
        var version = 1
        var library: Library
    }

    private var catalogueURL: URL { dataDirectory.appendingPathComponent("library.json") }

    /// An empty library if nothing was saved yet. A catalogue that cannot be
    /// read is set aside as `library.damaged.json` rather than overwritten.
    public func load() -> Library {
        guard let data = try? Data(contentsOf: catalogueURL) else { return Library() }
        do {
            return try JSONDecoder().decode(File.self, from: data).library
        } catch {
            let aside = dataDirectory.appendingPathComponent("library.damaged.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: catalogueURL, to: aside)
            return Library()
        }
    }

    public func save(_ library: Library) throws {
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(File(library: library)).write(to: catalogueURL, options: .atomic)
    }

    // MARK: - Audio files

    public func url(for track: Track) -> URL {
        musicDirectory.appendingPathComponent(track.fileName)
    }

    public func fileExists(for track: Track) -> Bool {
        FileManager.default.fileExists(atPath: url(for: track).path)
    }

    /// Copies an audio file into the music folder and returns the name it got
    /// there. A file with the same name is not replaced: the copy gets a
    /// numbered name instead.
    public func importFile(from source: URL) throws -> String {
        let manager = FileManager.default
        try manager.createDirectory(at: musicDirectory, withIntermediateDirectories: true)

        // Files picked through the document browser need this to be readable.
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let base = source.deletingPathExtension().lastPathComponent
        let ending = source.pathExtension.isEmpty ? "" : "." + source.pathExtension
        var name = base + ending
        var number = 2
        while manager.fileExists(atPath: musicDirectory.appendingPathComponent(name).path) {
            name = "\(base) \(number)\(ending)"
            number += 1
        }
        try manager.copyItem(at: source, to: musicDirectory.appendingPathComponent(name))
        return name
    }

    /// Audio files in the music folder (and its subfolders) that `library`
    /// does not list yet, as paths relative to the folder, sorted.
    public func unlistedFiles(in library: Library) -> [String] {
        unlistedFiles(known: Set(library.tracks.map(\.fileName)))
    }

    /// The same, from the file names the library already lists. Walks the
    /// whole music folder: with a big library, call it off the main thread.
    public func unlistedFiles(known: Set<String>) -> [String] {
        let manager = FileManager.default
        let root = musicDirectory.resolvingSymlinksInPath().path
        guard let enumerator = manager.enumerator(
            at: musicDirectory, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var found: [String] = []
        for case let url as URL in enumerator {
            guard Self.audioExtensions.contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            else { continue }
            let path = url.resolvingSymlinksInPath().path
            guard path.hasPrefix(root) else { continue }
            let relative = String(path.dropFirst(root.count).drop { $0 == "/" })
            let topFolder = relative.contains("/") ? String(relative.prefix { $0 != "/" }) : nil
            if let topFolder, excludedFolders.contains(topFolder) { continue }
            if !relative.isEmpty, !known.contains(relative) { found.append(relative) }
        }
        return found.sorted()
    }

    /// Deletes the track's audio file and cached waveform.
    public func deleteFiles(for track: Track) {
        try? FileManager.default.removeItem(at: url(for: track))
        try? FileManager.default.removeItem(at: waveformURL(for: track.id))
    }

    // MARK: - Waveform cache

    private func waveformURL(for id: UUID) -> URL {
        cacheDirectory.appendingPathComponent(id.uuidString + ".waveform")
    }

    public func saveWaveform(_ waveform: WaveformData, for id: UUID) throws {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try Self.encode(waveform).write(to: waveformURL(for: id), options: .atomic)
    }

    public func loadWaveform(for id: UUID) -> WaveformData? {
        guard let data = try? Data(contentsOf: waveformURL(for: id)) else { return nil }
        return Self.decodeWaveform(data)
    }

    private static let magic: [UInt8] = Array("CWF1".utf8)
    private static let headerLength = 16 // magic, rate (8 bytes), column count (4 bytes)

    /// Layout: "CWF1", columns per second (Float64, little-endian bits),
    /// column count (UInt32, little-endian), then the low, mid and high bands.
    static func encode(_ waveform: WaveformData) -> Data {
        var data = Data(magic)
        withUnsafeBytes(of: waveform.columnsPerSecond.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(waveform.columnCount).littleEndian) { data.append(contentsOf: $0) }
        data.append(contentsOf: waveform.low)
        data.append(contentsOf: waveform.mid)
        data.append(contentsOf: waveform.high)
        return data
    }

    static func decodeWaveform(_ data: Data) -> WaveformData? {
        let bytes = [UInt8](data)
        guard bytes.count >= headerLength, Array(bytes[0..<4]) == magic else { return nil }
        var rateBits: UInt64 = 0
        for offset in 0..<8 { rateBits |= UInt64(bytes[4 + offset]) << UInt64(8 * offset) }
        var count = 0
        for offset in 0..<4 { count |= Int(bytes[12 + offset]) << (8 * offset) }
        let rate = Double(bitPattern: rateBits)
        guard rate.isFinite, rate > 0, bytes.count == headerLength + 3 * count else { return nil }

        func band(_ index: Int) -> [UInt8] {
            let start = headerLength + index * count
            return Array(bytes[start..<start + count])
        }
        return WaveformData(columnsPerSecond: rate, low: band(0), mid: band(1), high: band(2))
    }
}
