import Analysis
import AudioEngine
import AVFoundation
import Foundation
import MusicLibrary
import Observation

/// The library as the app uses it: keeps the catalogue saved, analyses new
/// tracks in the background, loads tracks on decks and remembers their cues.
@MainActor
@Observable
final class LibraryModel {
    private(set) var library = Library()
    /// What can be searched of each track, ready for the search field.
    private(set) var searchIndex = SearchIndex()
    private(set) var lastError: String?
    /// The track being analysed in the background right now.
    private(set) var analysingTrackID: UUID?
    /// Which library track each deck holds, by deck index.
    private(set) var deckTrackIDs: [Int: UUID] = [:]

    /// The track picked with a controller's browse knob.
    private(set) var browseTrackID: UUID?
    var browseTrack: Track? { browseTrackID.flatMap { library.track($0) } }

    /// Folders outside the app whose new music is brought in by itself.
    private(set) var folders: [LinkedFolder] = []
    /// What the linked folders are doing or have just done, in words.
    private(set) var folderStatus: String?

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let saver: CatalogueSaver
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var scansAgain = false
    @ObservationIgnored private var folderTask: Task<Void, Never>?
    @ObservationIgnored private var lastFolderCheck = Date.distantPast
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private weak var mixer: MixerEngine?
    /// Tracks whose analysis failed in this session; not retried until relaunch.
    @ObservationIgnored private var failedAnalysis: Set<UUID> = []
    @ObservationIgnored private var genreTask: Task<Void, Never>?
    /// Tracks whose genre cannot be read in this session.
    @ObservationIgnored private var genreless: Set<UUID> = []

    init(store: LibraryStore = .standard(excludedFolders: [Recorder.folderName])) {
        self.store = store
        saver = CatalogueSaver(store: store)
        library = store.load()
        searchIndex = SearchIndex(library)
        folders = store.loadFolders()
        saver.onError = { [weak self] error in
            let reason = error.localizedDescription
            Task { @MainActor in
                self?.lastError = String(localized: "No se pudo guardar la biblioteca: \(reason)")
            }
        }
        rescan()
        checkFolders(automatic: true)
    }

    var pendingAnalysisCount: Int {
        library.tracks.filter { !$0.isAnalysed && !failedAnalysis.contains($0.id) }.count
    }

    // MARK: - Changes

    private func mutate(_ change: (inout Library) -> Void) {
        change(&library)
        searchIndex = SearchIndex(library, reusing: searchIndex)
        // Written off the main thread: with thousands of tracks the catalogue
        // takes long enough to write for the screen to stutter.
        saver.save(library)
    }

    /// Copies audio files and music videos into the app and adds them to the library.
    /// With `playlist`, they are put in that playlist as well.
    func importFiles(_ urls: [URL], into playlist: UUID? = nil) {
        var failures = 0
        var added: [Track] = []
        for url in urls {
            do {
                let name = try store.importFile(from: url)
                added.append(Self.newTrack(fileName: name))
            } catch {
                failures += 1
            }
        }
        lastError = failures > 0 ? String(localized: "No se pudieron importar \(failures) archivo(s).") : nil
        guard !added.isEmpty else { return }
        mutate { library in
            for track in added {
                library.add(track)
                if let playlist { library.addTrack(track.id, toPlaylist: playlist) }
            }
        }
        startAnalysis()
        readGenres()
    }

    /// Replaces the whole library with one from a backup. Songs whose files
    /// are not in the app's folder stay listed, and work once the files are back.
    func restore(_ saved: Library) {
        mutate { $0 = saved }
        rescan()
    }

    /// Picks up audio files put in the app's folder from outside (Files, Finder).
    /// The folder is walked off the main thread: it can hold thousands of files.
    func rescan() {
        startAnalysis()
        readGenres()
        guard scanTask == nil else {
            scansAgain = true
            return
        }
        let store = store
        let known = Set(library.tracks.map(\.fileName))
        scanTask = Task { [weak self] in
            let names = await Task.detached(priority: .userInitiated) {
                store.unlistedFiles(known: known)
            }.value
            guard let self else { return }
            self.scanTask = nil
            // Some may have been imported while the folder was being walked.
            let listed = Set(self.library.tracks.map(\.fileName))
            let fresh = names.filter { !listed.contains($0) }
            if !fresh.isEmpty {
                // Music of a folder linked from a playlist goes into it too.
                let homes = self.folders.compactMap { folder in
                    folder.playlist.map { (prefix: folder.name + "/", playlist: $0) }
                }
                self.mutate { library in
                    for name in fresh {
                        let track = Self.newTrack(fileName: name)
                        library.add(track)
                        for home in homes where name.hasPrefix(home.prefix) {
                            library.addTrack(track.id, toPlaylist: home.playlist)
                        }
                    }
                }
                self.startAnalysis()
                self.readGenres()
            }
            if self.scansAgain {
                self.scansAgain = false
                self.rescan()
            }
        }
    }

    // MARK: - Linked folders

    /// Starts keeping an eye on a folder picked in Files (iCloud Drive, a
    /// pendrive…): its music is copied into the app, now and whenever more
    /// appears in it. With `playlist`, that music goes into the playlist too.
    func link(_ url: URL, into playlist: UUID? = nil) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        else {
            lastError = String(localized: "No se pudo vincular la carpeta.")
            return
        }
        let name = store.folderName(for: url.lastPathComponent, among: folders)
        folders.append(LinkedFolder(name: name, bookmark: bookmark, playlist: playlist))
        saveFolders()
        checkFolders()
    }

    /// Stops watching the folder. The music already brought stays.
    func unlink(_ id: UUID) {
        folders.removeAll { $0.id == id }
        saveFolders()
    }

    private func saveFolders() {
        do {
            try store.saveFolders(folders)
        } catch {
            lastError = String(localized: "No se pudieron guardar las carpetas vinculadas.")
        }
    }

    /// Looks for new music in the linked folders and copies it into the app.
    /// `automatic` checks are not repeated within a minute and say nothing
    /// when there is nothing new.
    func checkFolders(automatic: Bool = false) {
        guard folderTask == nil, !folders.isEmpty else { return }
        if automatic, Date().timeIntervalSince(lastFolderCheck) < 60 { return }
        lastFolderCheck = Date()
        let store = store
        let list = folders
        folderTask = Task { [weak self] in
            var brought = 0
            var failed = 0
            var closed: [String] = []
            for folder in list {
                guard let self else { return }
                var isStale = false
                guard let source = try? URL(
                    resolvingBookmarkData: folder.bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale
                ) else {
                    closed.append(folder.name)
                    continue
                }
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                if isStale, let renewed = try? source.bookmarkData(
                    options: [], includingResourceValuesForKeys: nil, relativeTo: nil
                ) {
                    self.changeFolder(folder.id) { $0.bookmark = renewed }
                }

                let name = folder.name
                let seen = folder.seen
                self.folderStatus = String(localized: "Buscando música nueva en «\(name)»…")
                let pending = await Task.detached(priority: .utility) {
                    store.newFiles(in: source, seen: seen)
                }.value
                var done: Set<String> = []
                for (position, relative) in pending.enumerated() {
                    // Unlinked while it was being read.
                    guard self.folders.contains(where: { $0.id == folder.id }) else { break }
                    self.folderStatus = String(
                        localized: "Trayendo música de «\(name)»: \(String(position + 1)) de \(String(pending.count))"
                    )
                    let worked = await Task.detached(priority: .utility) {
                        (try? store.bring(relative, from: source, into: name)) != nil
                    }.value
                    if worked {
                        done.insert(relative)
                        brought += 1
                    } else {
                        failed += 1
                    }
                    if done.count >= 10 || position == pending.count - 1, !done.isEmpty {
                        let batch = done
                        done = []
                        self.changeFolder(folder.id) { $0.seen.formUnion(batch) }
                        self.rescan()
                    }
                }
            }
            guard let self else { return }
            self.folderTask = nil
            if brought > 0 {
                self.folderStatus = String(localized: "Música nueva de tus carpetas: \(String(brought)) archivo(s).")
            } else {
                self.folderStatus = automatic || failed > 0 || !closed.isEmpty
                    ? nil : String(localized: "No hay música nueva en tus carpetas.")
            }
            if let name = closed.first {
                self.lastError = String(localized: "No se puede abrir la carpeta «\(name)». Desvincúlala y vuelve a vincularla.")
            } else if failed > 0 {
                self.lastError = String(
                    localized: "No se pudieron traer \(String(failed)) archivo(s): puede que aún no hayan bajado de la nube. Se intentará de nuevo."
                )
            }
        }
    }

    private func changeFolder(_ id: UUID, _ change: (inout LinkedFolder) -> Void) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        change(&folders[index])
        saveFolders()
    }

    private static func newTrack(fileName: String) -> Track {
        let title = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        return Track(fileName: fileName, title: title)
    }

    /// Removes the track from the library and deletes its audio file.
    func delete(_ track: Track) {
        store.deleteFiles(for: track)
        mutate { $0.removeTrack(track.id) }
    }

    @discardableResult
    func createPlaylist(name: String) -> UUID {
        var id = UUID()
        mutate { id = $0.createPlaylist(name: name).id }
        return id
    }

    func deletePlaylist(_ id: UUID) {
        mutate { $0.deletePlaylist(id) }
    }

    func add(_ track: Track, toPlaylist id: UUID) {
        mutate { $0.addTrack(track.id, toPlaylist: id) }
    }

    /// Several at once, in the order given. With `source`, they leave that
    /// playlist: a move instead of a copy.
    func add(_ ids: [UUID], toPlaylist id: UUID, movingFrom source: UUID? = nil) {
        guard !ids.isEmpty else { return }
        mutate { library in
            for track in ids {
                library.addTrack(track, toPlaylist: id)
                if let source, source != id { library.removeTrack(track, fromPlaylist: source) }
            }
        }
    }

    func remove(_ ids: [UUID], fromPlaylist id: UUID) {
        guard !ids.isEmpty else { return }
        mutate { library in ids.forEach { library.removeTrack($0, fromPlaylist: id) } }
    }

    func remove(_ track: Track, fromPlaylist id: UUID) {
        mutate { $0.removeTrack(track.id, fromPlaylist: id) }
    }

    func moveTracks(inPlaylist id: UUID, fromOffsets offsets: IndexSet, toOffset destination: Int) {
        mutate { $0.moveTracks(inPlaylist: id, fromOffsets: offsets, toOffset: destination) }
    }

    // MARK: - Genres, tags and smart lists

    func label(_ track: Track, genre: String, tags: [String]) {
        mutate { $0.label(track.id, genre: genre, tags: tags) }
    }

    func createSmartList(name: String, filter: TrackFilter) -> UUID {
        var id = UUID()
        mutate { id = $0.createSmartList(name: name, filter: filter).id }
        return id
    }

    func deleteSmartList(_ id: UUID) {
        mutate { $0.deleteSmartList(id) }
    }

    /// Reads the genre written in each file that has not been looked at yet.
    /// Saves them a few at a time: each save writes the whole catalogue.
    private func readGenres() {
        guard genreTask == nil else { return }
        let pending = library.tracks.filter { $0.genre == nil && !genreless.contains($0.id) }
        guard !pending.isEmpty else { return }
        genreTask = Task { [weak self] in
            var found: [UUID: String] = [:]
            for (position, track) in pending.enumerated() {
                guard let self else { return }
                if self.store.fileExists(for: track) {
                    found[track.id] = await Self.genre(of: self.store.url(for: track)) ?? ""
                } else {
                    self.genreless.insert(track.id)
                }
                if found.count >= 50 || position == pending.count - 1, !found.isEmpty {
                    let batch = found
                    found = [:]
                    self.mutate { library in
                        for (id, genre) in batch {
                            // The user may have typed one meanwhile.
                            library.update(id) { if $0.genre == nil { $0.genre = genre } }
                        }
                    }
                }
            }
            self?.genreTask = nil
        }
    }

    private static func genre(of url: URL) async -> String? {
        guard let items = try? await AVURLAsset(url: url).load(.metadata) else { return nil }
        let places: [AVMetadataIdentifier] = [
            .id3MetadataContentType, .iTunesMetadataUserGenre, .quickTimeMetadataGenre, .quickTimeUserDataGenre,
        ]
        for place in places {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: place).first,
                  let text = try? await item.load(.stringValue)
            else { continue }
            let genre = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Old files carry a number in brackets instead of a name.
            if !genre.isEmpty, !genre.hasPrefix("("), Int(genre) == nil { return genre }
        }
        return nil
    }

    // MARK: - Browsing from a controller

    /// Moves the selection through the library in title order.
    func browse(by steps: Int) {
        let tracks = library.search("", sort: .title, index: searchIndex)
        guard !tracks.isEmpty, steps != 0 else { return }
        let current = tracks.firstIndex { $0.id == browseTrackID } ?? (steps > 0 ? -1 : tracks.count)
        browseTrackID = tracks[min(max(current + steps, 0), tracks.count - 1)].id
    }

    // MARK: - Decks

    /// Saves cue points with their track whenever they change on a deck.
    func attach(to mixer: MixerEngine) {
        self.mixer = mixer
        for deck in mixer.decks {
            deck.onCuesChanged = { [weak self, weak deck] in
                guard let self, let deck else { return }
                self.saveCues(of: deck)
            }
        }
    }

    /// The file of the track on a deck, if it is one that may carry a picture.
    func videoURL(onDeck index: Int) -> URL? {
        guard let id = deckTrackIDs[index], let track = library.track(id), track.mayHaveVideo else { return nil }
        return store.url(for: track)
    }

    /// The words of the track on a deck, if the user keeps an .lrc file with
    /// the same name next to it.
    func lyrics(onDeck index: Int) -> Lyrics? {
        guard let id = deckTrackIDs[index], let track = library.track(id) else { return nil }
        let url = store.url(for: track).deletingPathExtension().appendingPathExtension("lrc")
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 300_000,
              let data = try? Data(contentsOf: url)
        else { return nil }
        // Old files are often not UTF-8.
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return Lyrics(lrc: text)
    }

    private func saveCues(of deck: Deck) {
        guard let id = deckTrackIDs[deck.index] else { return }
        let cuePoint = deck.cuePoint
        let hotCues = deck.hotCues
        mutate { library in
            library.update(id) {
                $0.cuePoint = cuePoint
                $0.hotCues = hotCues
            }
        }
    }

    /// Loads a library track on a deck, reusing its saved analysis and cues.
    /// Returns whether the track ended up on the deck.
    @discardableResult
    func load(_ track: Track, into deck: Deck) async -> Bool {
        guard store.fileExists(for: track) else {
            lastError = String(localized: "No se encuentra el archivo de «\(track.title)».")
            return false
        }
        var known: TrackFacts?
        if let analysis = track.analysis, let waveform = store.loadWaveform(for: track.id) {
            known = TrackFacts(
                title: track.title, artist: track.artist, duration: track.duration,
                analysis: analysis, waveform: waveform
            )
        }

        guard let facts = await deck.load(url: store.url(for: track), known: known) else { return false }
        deckTrackIDs[deck.index] = track.id
        // The track may have gained cues, or been deleted, while it was loading.
        guard let current = library.track(track.id) else { return true }
        deck.restoreCues(cuePoint: current.cuePoint ?? 0, hotCues: current.hotCues)

        if known == nil { remember(facts, for: track.id) }
        mutate { library in
            library.update(track.id) {
                $0.playCount += 1
                $0.lastPlayed = Date()
            }
        }
        return true
    }

    private func remember(_ facts: TrackFacts, for id: UUID) {
        if let waveform = facts.waveform {
            try? store.saveWaveform(waveform, for: id)
        }
        mutate { library in
            library.update(id) {
                $0.title = facts.title
                $0.artist = facts.artist
                $0.duration = facts.duration
                $0.analysis = facts.analysis
            }
        }
    }

    /// Overall intensity of an analysed track, 0…1, from its saved waveform.
    func energy(of track: Track) -> Double? {
        guard track.isAnalysed, let waveform = store.loadWaveform(for: track.id) else { return nil }
        return TrackStructure.energy(of: waveform)
    }

    // MARK: - Background analysis

    /// Analyses tracks one at a time until none are left. Each one is decoded
    /// whole, so running several at once would cost too much memory.
    private func startAnalysis() {
        guard analysisTask == nil else { return }
        analysisTask = Task { [weak self] in
            while let next = self?.nextToAnalyse() {
                // Analysing is heavy work: leave the processor to the music
                // while something is playing.
                while self?.mixer?.decks.contains(where: \.isPlaying) == true {
                    try? await Task.sleep(for: .seconds(2))
                }
                await self?.analyse(next)
            }
            self?.analysingTrackID = nil
            self?.analysisTask = nil
        }
    }

    private func nextToAnalyse() -> Track? {
        library.tracks.first { !$0.isAnalysed && !failedAnalysis.contains($0.id) }
    }

    private func analyse(_ track: Track) async {
        analysingTrackID = track.id
        do {
            let facts = try await TrackInspector.inspect(url: store.url(for: track))
            // Loading it on a deck meanwhile may already have filled it in.
            if library.track(track.id)?.isAnalysed == false {
                remember(facts, for: track.id)
            }
        } catch {
            failedAnalysis.insert(track.id)
        }
    }
}

/// Writes the catalogue off the main thread, one write at a time. When
/// changes come faster than they can be written, only the latest is.
private final class CatalogueSaver: @unchecked Sendable {
    private let store: LibraryStore
    private let queue = DispatchQueue(label: "library.save", qos: .utility)
    private let lock = NSLock()
    private var waiting: Library?
    private var isScheduled = false
    /// Called on the saving queue. Set once, before the first save.
    var onError: (@Sendable (Error) -> Void)?

    init(store: LibraryStore) {
        self.store = store
    }

    func save(_ library: Library) {
        lock.lock()
        waiting = library
        let schedules = !isScheduled
        isScheduled = true
        lock.unlock()
        guard schedules else { return }
        queue.async { [self] in
            lock.lock()
            let next = waiting
            waiting = nil
            isScheduled = false
            lock.unlock()
            guard let next else { return }
            do {
                try store.save(next)
            } catch {
                onError?(error)
            }
        }
    }
}
