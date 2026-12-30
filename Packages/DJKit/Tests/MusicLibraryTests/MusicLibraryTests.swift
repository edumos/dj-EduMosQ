import Analysis
import MusicLibrary
import XCTest

final class MusicLibraryTests: XCTestCase {
    private func track(
        _ title: String, artist: String? = nil, bpm: Double? = nil, key: MusicalKey? = nil,
        added: TimeInterval = 0
    ) -> Track {
        Track(
            fileName: title + ".mp3", title: title, artist: artist,
            dateAdded: Date(timeIntervalSince1970: added),
            analysis: bpm == nil && key == nil ? nil : AnalysisResult(bpm: bpm, firstBeatOffset: 0, key: key)
        )
    }

    private let aMinor = MusicalKey(tonic: 9, isMinor: true) // 8A
    private let cMajor = MusicalKey(tonic: 0, isMinor: false) // 8B
    private let eMinor = MusicalKey(tonic: 4, isMinor: true) // 9A
    private let fSharpMajor = MusicalKey(tonic: 6, isMinor: false) // 2B

    // MARK: - Tracks and playlists

    func testAddUpdateRemove() {
        var library = Library()
        let one = track("Uno")
        library.add(one)
        library.add(one) // same id: ignored
        XCTAssertEqual(library.tracks.count, 1)
        XCTAssertEqual(library.track(fileName: "Uno.mp3")?.id, one.id)

        XCTAssertTrue(library.update(one.id) { $0.playCount = 3 })
        XCTAssertEqual(library.track(one.id)?.playCount, 3)
        XCTAssertFalse(library.update(UUID()) { $0.playCount = 9 })

        XCTAssertEqual(library.removeTrack(one.id)?.id, one.id)
        XCTAssertNil(library.removeTrack(one.id))
        XCTAssertTrue(library.tracks.isEmpty)
    }

    func testPlaylists() {
        var library = Library()
        let tracks = ["A", "B", "C", "D"].map { track($0) }
        tracks.forEach { library.add($0) }

        let playlist = library.createPlaylist(name: "  Viernes  ")
        XCTAssertEqual(library.playlist(playlist.id)?.name, "Viernes")
        XCTAssertEqual(library.createPlaylist(name: "   ").name, "Playlist")

        for item in tracks { library.addTrack(item.id, toPlaylist: playlist.id) }
        library.addTrack(tracks[0].id, toPlaylist: playlist.id) // already there
        library.addTrack(UUID(), toPlaylist: playlist.id) // not in the library
        XCTAssertEqual(library.tracks(inPlaylist: playlist.id).map(\.title), ["A", "B", "C", "D"])

        library.moveTracks(inPlaylist: playlist.id, fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(library.tracks(inPlaylist: playlist.id).map(\.title), ["B", "C", "A", "D"])
        library.moveTracks(inPlaylist: playlist.id, fromOffsets: IndexSet([2, 3]), toOffset: 0)
        XCTAssertEqual(library.tracks(inPlaylist: playlist.id).map(\.title), ["A", "D", "B", "C"])
        library.moveTracks(inPlaylist: playlist.id, fromOffsets: IndexSet(integer: 0), toOffset: 4)
        XCTAssertEqual(library.tracks(inPlaylist: playlist.id).map(\.title), ["D", "B", "C", "A"])

        library.removeTrack(tracks[1].id, fromPlaylist: playlist.id)
        XCTAssertEqual(library.tracks(inPlaylist: playlist.id).map(\.title), ["D", "C", "A"])
        XCTAssertEqual(library.tracks.count, 4)

        library.removeTrack(tracks[2].id) // leaves the library and the playlist
        XCTAssertEqual(library.tracks(inPlaylist: playlist.id).map(\.title), ["D", "A"])

        library.renamePlaylist(playlist.id, to: "Sábado")
        XCTAssertEqual(library.playlist(playlist.id)?.name, "Sábado")
        library.deletePlaylist(playlist.id)
        XCTAssertNil(library.playlist(playlist.id))
        XCTAssertEqual(library.tracks.count, 3)
    }

    // MARK: - Search and sort

    func testSearchIgnoresCaseAndAccents() {
        var library = Library()
        library.add(track("Corazón Partío", artist: "Alejandro Sanz", bpm: 96, key: aMinor))
        library.add(track("Around the World", artist: "Daft Punk", bpm: 121.3, key: cMajor))
        library.add(track("Sin analizar"))

        XCTAssertEqual(library.search("corazon", sort: .title).map(\.title), ["Corazón Partío"])
        XCTAssertEqual(library.search("DAFT world", sort: .title).map(\.title), ["Around the World"])
        XCTAssertEqual(library.search("sanz daft", sort: .title).count, 0)
        XCTAssertEqual(library.search("8a", sort: .title).map(\.title), ["Corazón Partío"])
        XCTAssertEqual(library.search("121", sort: .title).map(\.title), ["Around the World"])
        XCTAssertEqual(library.search("   ", sort: .title).count, 3)
    }

    func testSorting() {
        var library = Library()
        library.add(track("Beta", artist: "Zeta", bpm: 128, key: eMinor, added: 30))
        library.add(track("alfa", artist: "Ómicron", bpm: 100, key: cMajor, added: 10))
        library.add(track("Gamma", added: 20))

        XCTAssertEqual(library.search("", sort: .title).map(\.title), ["alfa", "Beta", "Gamma"])
        XCTAssertEqual(library.search("", sort: .artist).map(\.title), ["alfa", "Beta", "Gamma"])
        XCTAssertEqual(library.search("", sort: .bpm).map(\.title), ["alfa", "Beta", "Gamma"])
        XCTAssertEqual(library.search("", sort: .key).map(\.title), ["alfa", "Beta", "Gamma"]) // 8B, 9A, none
        XCTAssertEqual(library.search("", sort: .dateAdded).map(\.title), ["Beta", "Gamma", "alfa"])
        XCTAssertEqual(library.search("", sort: nil).map(\.title), ["Beta", "alfa", "Gamma"])
    }

    // MARK: - Suggestions

    func testSuggestionsRankKeyThenTempo() {
        var library = Library()
        let playing = track("Sonando", bpm: 124, key: aMinor)
        library.add(playing)
        library.add(track("Misma tonalidad", bpm: 126, key: aMinor))
        library.add(track("Relativa", bpm: 124, key: cMajor))
        library.add(track("Vecina", bpm: 122, key: eMinor))
        library.add(track("Choca", bpm: 124, key: fSharpMajor))
        library.add(track("Muy rápida", bpm: 150, key: aMinor))
        library.add(track("Mitad de tempo", bpm: 62, key: aMinor))
        library.add(track("Sin tonalidad", bpm: 124))
        library.add(track("Sin analizar"))

        let found = library.suggestions(bpm: 124, key: aMinor, excluding: [playing.id])
        XCTAssertEqual(
            found.map(\.track.title),
            ["Mitad de tempo", "Misma tonalidad", "Relativa", "Vecina", "Sin tonalidad"]
        )
        XCTAssertEqual(found[0].keyMatch, .same)
        XCTAssertEqual(found[0].tempoChange, 0, accuracy: 1e-9)
        XCTAssertEqual(found[1].tempoChange, 124.0 / 126.0 - 1, accuracy: 1e-9)
        XCTAssertEqual(found[2].keyMatch, .compatible)
        XCTAssertEqual(found[4].keyMatch, .unknown)

        // Without a key for what is playing, only tempo counts.
        let byTempo = library.suggestions(bpm: 124, key: nil, excluding: [playing.id])
        XCTAssertEqual(byTempo.count, 6)
        XCTAssertTrue(byTempo.allSatisfy { $0.keyMatch == .unknown })

        XCTAssertEqual(library.suggestions(bpm: 124, key: aMinor, limit: 2).count, 2)
        XCTAssertTrue(library.suggestions(bpm: 0, key: aMinor).isEmpty)
    }

    // MARK: - Store

    private func makeStore() throws -> LibraryStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicLibraryTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return LibraryStore(
            musicDirectory: root.appendingPathComponent("Music", isDirectory: true),
            dataDirectory: root.appendingPathComponent("Data", isDirectory: true),
            cacheDirectory: root.appendingPathComponent("Cache", isDirectory: true),
            excludedFolders: ["Grabaciones"]
        )
    }

    func testSaveAndLoadRoundTrip() throws {
        let store = try makeStore()
        XCTAssertEqual(store.load(), Library())

        var library = Library()
        var saved = track("Guardada", artist: "Alguien", bpm: 123.45, key: aMinor, added: 1_000)
        saved.duration = 215.5
        saved.cuePoint = 1.25
        saved.hotCues = [0.5, nil, 32.0, nil, nil, nil, nil, nil]
        saved.playCount = 2
        library.add(saved)
        library.add(track("Pendiente"))
        let playlist = library.createPlaylist(name: "Lista")
        library.addTrack(saved.id, toPlaylist: playlist.id)

        try store.save(library)
        XCTAssertEqual(store.load(), library)
    }

    func testDamagedCatalogueIsSetAside() throws {
        let store = try makeStore()
        try FileManager.default.createDirectory(at: store.dataDirectory, withIntermediateDirectories: true)
        let catalogue = store.dataDirectory.appendingPathComponent("library.json")
        try Data("not json".utf8).write(to: catalogue)

        XCTAssertEqual(store.load(), Library())
        XCTAssertFalse(FileManager.default.fileExists(atPath: catalogue.path))
        let aside = store.dataDirectory.appendingPathComponent("library.damaged.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: aside.path))
    }

    func testImportScanAndDelete() throws {
        let store = try makeStore()
        let outside = store.dataDirectory.deletingLastPathComponent().appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let source = outside.appendingPathComponent("Tema.mp3")
        try Data([1, 2, 3]).write(to: source)

        XCTAssertEqual(try store.importFile(from: source), "Tema.mp3")
        XCTAssertEqual(try store.importFile(from: source), "Tema 2.mp3") // never overwrites
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path)) // a copy, not a move

        // Files dropped in from outside, including in a subfolder; non-audio is ignored.
        let folder = store.musicDirectory.appendingPathComponent("Sets", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([4]).write(to: folder.appendingPathComponent("Directo.WAV"))
        try Data([5]).write(to: store.musicDirectory.appendingPathComponent("notas.txt"))
        // The app's own recordings are not library tracks.
        let recordings = store.musicDirectory.appendingPathComponent("Grabaciones", isDirectory: true)
        try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        try Data([6]).write(to: recordings.appendingPathComponent("Mezcla.m4a"))

        var library = Library()
        XCTAssertEqual(store.unlistedFiles(in: library), ["Sets/Directo.WAV", "Tema 2.mp3", "Tema.mp3"])

        let listed = Track(fileName: "Tema.mp3", title: "Tema")
        library.add(listed)
        XCTAssertEqual(store.unlistedFiles(in: library), ["Sets/Directo.WAV", "Tema 2.mp3"])
        XCTAssertTrue(store.fileExists(for: listed))

        store.deleteFiles(for: listed)
        XCTAssertFalse(store.fileExists(for: listed))
    }

    func testWaveformCacheRoundTrip() throws {
        let store = try makeStore()
        let id = UUID()
        XCTAssertNil(store.loadWaveform(for: id))

        let waveform = WaveformData(
            columnsPerSecond: 150, low: [0, 10, 255, 3], mid: [1, 2, 3, 4], high: [9, 8, 7, 6]
        )
        try store.saveWaveform(waveform, for: id)
        XCTAssertEqual(store.loadWaveform(for: id), waveform)

        let empty = WaveformData(columnsPerSecond: 37.5, low: [], mid: [], high: [])
        try store.saveWaveform(empty, for: id)
        XCTAssertEqual(store.loadWaveform(for: id), empty)

        // A truncated or foreign file reads as "no waveform", not as garbage.
        let file = store.cacheDirectory.appendingPathComponent(id.uuidString + ".waveform")
        try Data("CWF1 short".utf8).write(to: file)
        XCTAssertNil(store.loadWaveform(for: id))
        try Data().write(to: file)
        XCTAssertNil(store.loadWaveform(for: id))
    }

    func testLinkedFolderBringsOnlyWhatIsNew() throws {
        let store = try makeStore()
        let manager = FileManager.default
        let outside = store.dataDirectory.deletingLastPathComponent().appendingPathComponent("Nube", isDirectory: true)
        let sub = outside.appendingPathComponent("Salsa", isDirectory: true)
        try manager.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data([1]).write(to: outside.appendingPathComponent("Uno.mp3"))
        try Data([2]).write(to: sub.appendingPathComponent("Dos.M4A"))
        try Data([3]).write(to: sub.appendingPathComponent("Dos.lrc"))
        try Data([4]).write(to: outside.appendingPathComponent("notas.txt"))
        try Data([5]).write(to: outside.appendingPathComponent(".oculto.mp3"))
        // Still in the cloud: listed by its real name.
        try Data([6]).write(to: sub.appendingPathComponent(".Tres.mp3.icloud"))

        XCTAssertEqual(
            store.newFiles(in: outside, seen: []), ["Salsa/Dos.M4A", "Salsa/Dos.lrc", "Salsa/Tres.mp3", "Uno.mp3"]
        )
        XCTAssertEqual(store.newFiles(in: outside, seen: ["Uno.mp3", "Salsa/Tres.mp3"]), ["Salsa/Dos.M4A", "Salsa/Dos.lrc"])

        XCTAssertEqual(try store.bring("Salsa/Dos.M4A", from: outside, into: "Nube"), "Nube/Salsa/Dos.M4A")
        XCTAssertEqual(try store.bring("Uno.mp3", from: outside, into: "Nube"), "Nube/Uno.mp3")
        XCTAssertEqual(store.unlistedFiles(in: Library()), ["Nube/Salsa/Dos.M4A", "Nube/Uno.mp3"])
        XCTAssertEqual(try Data(contentsOf: store.musicDirectory.appendingPathComponent("Nube/Uno.mp3")), Data([1]))
        // Bringing it again changes nothing; a file that is not there fails.
        XCTAssertEqual(try store.bring("Uno.mp3", from: outside, into: "Nube"), "Nube/Uno.mp3")
        XCTAssertThrowsError(try store.bring("Falta.mp3", from: outside, into: "Nube"))

        var folders = [LinkedFolder(name: "Nube", bookmark: Data([9]), seen: ["Uno.mp3"])]
        XCTAssertEqual(store.loadFolders(), [])
        try store.saveFolders(folders)
        XCTAssertEqual(store.loadFolders(), folders)
        XCTAssertEqual(store.folderName(for: "Nube", among: folders), "Nube 2")
        XCTAssertEqual(store.folderName(for: "grabaciones", among: folders), "grabaciones 2")
        XCTAssertEqual(store.folderName(for: "  ", among: folders), "Carpeta")
        folders.removeAll()
        XCTAssertEqual(store.folderName(for: "Nube", among: folders), "Nube")
    }
}
