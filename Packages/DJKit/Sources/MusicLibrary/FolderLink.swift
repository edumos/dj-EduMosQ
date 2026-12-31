import Foundation

/// A folder outside the app (iCloud Drive, a pendrive, another app) that the
/// library keeps an eye on: whatever music appears in it is copied into the
/// app, so it is there without a network when the party starts.
public struct LinkedFolder: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    /// The folder's name, also the name of its copy inside the app.
    public var name: String
    /// What the system needs to open the folder again in a later session.
    public var bookmark: Data
    /// Files already brought, as paths inside the folder. A song brought
    /// once is not brought again, even if it is deleted from the library.
    public var seen: Set<String>
    /// The playlist its music is also put in, if it was linked from one.
    public var playlist: UUID?

    public init(
        id: UUID = UUID(), name: String, bookmark: Data, seen: Set<String> = [], playlist: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.bookmark = bookmark
        self.seen = seen
        self.playlist = playlist
    }
}

extension LibraryStore {
    private var foldersURL: URL { dataDirectory.appendingPathComponent("folders.json") }

    public func loadFolders() -> [LinkedFolder] {
        guard let data = try? Data(contentsOf: foldersURL) else { return [] }
        return (try? JSONDecoder().decode([LinkedFolder].self, from: data)) ?? []
    }

    public func saveFolders(_ folders: [LinkedFolder]) throws {
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(folders).write(to: foldersURL, options: .atomic)
    }

    /// A name for the copy of a linked folder that no other linked folder
    /// uses and that is not one of the app's own folders.
    public func folderName(for wanted: String, among folders: [LinkedFolder]) -> String {
        let cleaned = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty || cleaned.hasPrefix(".") ? "Carpeta" : cleaned
        let taken = Set(folders.map { $0.name.lowercased() }).union(excludedFolders.map { $0.lowercased() })
        var name = base
        var number = 2
        while taken.contains(name.lowercased()) {
            name = "\(base) \(number)"
            number += 1
        }
        return name
    }

    /// What is brought from a linked folder: music, and the words of songs.
    static let linkedExtensions: Set<String> = audioExtensions.union(["lrc"])

    /// Files of `source` (and its subfolders) that were not brought yet, as
    /// paths inside it, sorted. Slow on a folder in the cloud: asking for
    /// the list makes the system fetch it. Call it off the main thread.
    public func newFiles(in source: URL, seen: Set<String>) -> [String] {
        var found: Set<String> = []
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &failure) { folder in
            let root = folder.resolvingSymlinksInPath().path
            guard let enumerator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants]
            ) else { return }
            for case let url as URL in enumerator {
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { continue }
                let path = url.resolvingSymlinksInPath().path
                guard path.hasPrefix(root) else { continue }
                var parts = String(path.dropFirst(root.count)).split(separator: "/").map { String($0) }
                guard let last = parts.last else { continue }
                // A file that is still in the cloud may show up as a hidden
                // stand-in: ".Song.mp3.icloud".
                let name = Self.realName(ofPlaceholder: last) ?? last
                guard !name.hasPrefix("."), !parts.dropLast().contains(where: { $0.hasPrefix(".") }),
                      Self.linkedExtensions.contains((name as NSString).pathExtension.lowercased())
                else { continue }
                parts[parts.count - 1] = name
                let relative = parts.joined(separator: "/")
                if !seen.contains(relative) { found.insert(relative) }
            }
        }
        return found.sorted()
    }

    static func realName(ofPlaceholder name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 else { return nil }
        return String(name.dropFirst().dropLast(7))
    }

    /// Copies one file of a linked folder into the app, under the folder's
    /// name, downloading it first if it is still in the cloud (which can
    /// take long). Returns the path it got inside the music folder. A file
    /// that is already there is left as it is. Call it off the main thread.
    @discardableResult
    public func bring(_ relative: String, from source: URL, into folderName: String) throws -> String {
        let manager = FileManager.default
        let file = source.appendingPathComponent(relative)
        let target = folderName + "/" + relative
        let destination = musicDirectory.appendingPathComponent(target)
        if manager.fileExists(atPath: destination.path) { return target }
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        #if !os(Linux)
        if !manager.fileExists(atPath: file.path) {
            try? manager.startDownloadingUbiquitousItem(at: file)
        }
        #endif
        var failure: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &failure) { readable in
            do {
                try manager.copyItem(at: readable, to: destination)
            } catch {
                copyError = error
            }
        }
        if let failure { throw failure }
        if let copyError { throw copyError }
        return target
    }
}
