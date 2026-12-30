import Analysis
import XCTest
@testable import MusicLibrary

final class SmartListTests: XCTestCase {
    private let aMinor = MusicalKey(tonic: 9, isMinor: true) // 8A
    private let cMajor = MusicalKey(tonic: 0, isMinor: false) // 8B
    private let eMinor = MusicalKey(tonic: 4, isMinor: true) // 9A
    private let fSharpMinor = MusicalKey(tonic: 6, isMinor: true) // 11A

    private func track(
        _ title: String, bpm: Double? = nil, key: MusicalKey? = nil, genre: String? = nil, tags: [String] = []
    ) -> Track {
        Track(
            fileName: title + ".mp3", title: title,
            analysis: bpm == nil && key == nil ? nil : AnalysisResult(bpm: bpm, firstBeatOffset: 0, key: key),
            genre: genre, tags: tags
        )
    }

    private func party() -> Library {
        var library = Library()
        library.add(track("Lenta", bpm: 96, key: aMinor, genre: "Bachata", tags: ["boda"]))
        library.add(track("Media", bpm: 121.3, key: cMajor, genre: "House", tags: ["boda", "para abrir"]))
        library.add(track("Rápida", bpm: 128, key: eMinor, genre: "house"))
        library.add(track("Lejana", bpm: 126, key: fSharpMinor, genre: "Techno", tags: ["Cierre"]))
        library.add(track("Sin analizar"))
        return library
    }

    func testFiltersCombine() {
        let library = party()
        func titles(_ filter: TrackFilter, _ query: String = "") -> [String] {
            library.search(query, sort: .title, filter: filter).map(\.title)
        }

        XCTAssertEqual(titles(TrackFilter()).count, 5)
        XCTAssertEqual(titles(TrackFilter(minimumBPM: 120, maximumBPM: 128)), ["Lejana", "Media", "Rápida"])
        XCTAssertEqual(titles(TrackFilter(maximumBPM: 100)), ["Lenta"])
        // Genres ignore case; one of several is enough.
        XCTAssertEqual(titles(TrackFilter(genres: ["HOUSE"])), ["Media", "Rápida"])
        XCTAssertEqual(titles(TrackFilter(genres: ["House", "Techno"])), ["Lejana", "Media", "Rápida"])
        // Every tag is needed.
        XCTAssertEqual(titles(TrackFilter(tags: ["boda"])), ["Lenta", "Media"])
        XCTAssertEqual(titles(TrackFilter(tags: ["boda", "Para abrir"])), ["Media"])
        XCTAssertEqual(titles(TrackFilter(keys: ["8A", "9A"])), ["Lenta", "Rápida"])
        // All together, and with words on top.
        XCTAssertEqual(titles(TrackFilter(minimumBPM: 120, genres: ["house"], tags: ["boda"])), ["Media"])
        XCTAssertEqual(titles(TrackFilter(genres: ["house"]), "rap"), ["Rápida"])
        XCTAssertEqual(titles(TrackFilter(genres: ["salsa"])), [])
    }

    func testQueryUnderstandsTemposTagsAndGenres() {
        let library = party()
        func titles(_ query: String) -> [String] { library.search(query, sort: .title).map(\.title) }

        XCTAssertEqual(titles("120-128"), ["Lejana", "Media", "Rápida"])
        XCTAssertEqual(titles("120-128 house"), ["Media", "Rápida"])
        XCTAssertEqual(titles("#boda"), ["Lenta", "Media"])
        XCTAssertEqual(titles("#bo 90-100"), ["Lenta"])
        XCTAssertEqual(titles("techno"), ["Lejana"])
        XCTAssertEqual(titles("cierre"), ["Lejana"])
        // Not a tempo range: looked for as a word.
        XCTAssertEqual(titles("5-900"), [])
    }

    func testIndexGivesTheSameAnswers() {
        let library = party()
        let index = SearchIndex(library)
        for query in ["", "house", "#boda", "8a", "121", "120-128 rap", "nada"] {
            XCTAssertEqual(
                library.search(query, sort: .title, index: index), library.search(query, sort: .title), query
            )
        }
    }

    func testIndexKeepsEveryOrder() {
        var library = party()
        var index = SearchIndex(library)
        for sort in TrackSort.allCases {
            XCTAssertEqual(
                library.search("", sort: sort, index: index).map(\.title),
                library.search("", sort: sort).map(\.title), sort.rawValue
            )
        }
        // Small changes are worked into the index that was there.
        let id = library.tracks[2].id
        library.update(id) {
            $0.title = "Aaa 10"
            $0.artist = "Zulú"
        }
        library.add(Track(fileName: "nueva.mp3", title: "Aaa 2", artist: "ábaco"))
        let first = library.tracks[0].id
        library.removeTrack(first)
        index = SearchIndex(library, reusing: index)
        for sort in TrackSort.allCases {
            XCTAssertEqual(
                library.search("", sort: sort, index: index).map(\.title),
                library.search("", sort: sort).map(\.title), sort.rawValue
            )
            XCTAssertEqual(
                library.search("", sort: sort, index: index).map(\.title),
                library.search("", sort: sort, index: SearchIndex(library)).map(\.title), sort.rawValue
            )
        }
        XCTAssertEqual(library.search("zulu", sort: .title, index: index).map(\.title), ["Aaa 10"])
        XCTAssertEqual(Array(library.search("", sort: .title, index: index).map(\.title).prefix(2)), ["Aaa 2", "Aaa 10"])
    }

    func testCompatibleKeys() {
        XCTAssertEqual(TrackFilter.compatibleKeys(with: aMinor), ["8A", "8B", "7A", "9A"])
        let twelve = MusicalKey(tonic: 1, isMinor: true) // C♯m, 12A
        XCTAssertEqual(TrackFilter.compatibleKeys(with: twelve), ["12A", "12B", "11A", "1A"])
    }

    func testLabelsAreCleanedAndListed() {
        var library = party()
        let id = library.tracks[4].id
        library.label(id, genre: "  Salsa ", tags: ["#Boda", "boda", " ", "#verano"])
        XCTAssertEqual(library.track(id)?.genre, "Salsa")
        XCTAssertEqual(library.track(id)?.tags, ["Boda", "verano"])
        XCTAssertEqual(library.genres, ["Bachata", "House", "Salsa", "Techno"])
        XCTAssertEqual(library.tags, ["boda", "Cierre", "para abrir", "verano"])
    }

    func testSmartListsFillThemselvesAndAreSaved() throws {
        var library = party()
        let list = library.createSmartList(name: " Boda house ", filter: TrackFilter(genres: ["house"], tags: ["boda"]))
        XCTAssertEqual(list.name, "Boda house")
        func titles() -> [String] {
            library.search("", sort: .title, filter: library.smartList(list.id)?.filter ?? TrackFilter()).map(\.title)
        }
        XCTAssertEqual(titles(), ["Media"])

        // A track that comes to meet the filter joins the list by itself.
        library.label(library.tracks[2].id, genre: "House", tags: ["boda"])
        XCTAssertEqual(titles(), ["Media", "Rápida"])

        let saved = try JSONEncoder().encode(library)
        let reopened = try JSONDecoder().decode(Library.self, from: saved)
        XCTAssertEqual(reopened.smartLists, library.smartLists)
        XCTAssertEqual(reopened.tracks.map(\.tags), library.tracks.map(\.tags))
        XCTAssertEqual(reopened.tracks.map(\.genre), library.tracks.map(\.genre))

        library.deleteSmartList(list.id)
        XCTAssertNil(library.smartList(list.id))
    }

    func testLibrariesFromBeforeStillOpen() throws {
        let old = """
        {"tracks":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","fileName":"a.mp3","title":"A","duration":0,\
        "dateAdded":0,"hotCues":[],"playCount":2}],"playlists":[]}
        """
        let library = try JSONDecoder().decode(Library.self, from: Data(old.utf8))
        XCTAssertEqual(library.tracks.first?.playCount, 2)
        XCTAssertNil(library.tracks.first?.genre)
        XCTAssertEqual(library.tracks.first?.tags, [])
        XCTAssertEqual(library.smartLists, [])
    }
}
