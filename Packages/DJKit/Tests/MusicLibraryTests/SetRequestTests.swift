import Analysis
import MusicLibrary
import XCTest

final class SetRequestTests: XCTestCase {
    private let genres = ["Techno", "House", "Tech House", "Deep House", "Reggaeton", "Salsa"]

    func testReadsARequestWrittenInAHurry() {
        let request = SetRequest.parse(
            "quiero que pongas 12 canaciones q tengan entre 125-135 bpm y vaya subiendo en energia , no quiero q pase de mas de 1 1/2 cada cancion.. tienes q mantener el ritmo y la energia .. el genero puede ser tecno , house",
            genres: ["Techno", "House", "Salsa"]
        )
        XCTAssertEqual(request.count, 12)
        XCTAssertEqual(request.minimumBPM, 125)
        XCTAssertEqual(request.maximumBPM, 135)
        XCTAssertEqual(request.shape, .rising)
        XCTAssertEqual(request.secondsPerTrack, 90)
        XCTAssertEqual(Set(request.genres), ["Techno", "House"])
        XCTAssertEqual(request.excludedGenres, [])
        XCTAssertEqual(request.missingGenres, [])
        XCTAssertNil(request.totalMinutes)
    }

    func testReadsEnglish() {
        let request = SetRequest.parse(
            "15 tracks between 120 and 126 bpm, building energy, 2 minutes each", genres: genres
        )
        XCTAssertEqual(request.count, 15)
        XCTAssertEqual(request.minimumBPM, 120)
        XCTAssertEqual(request.maximumBPM, 126)
        XCTAssertEqual(request.shape, .rising)
        XCTAssertEqual(request.secondsPerTrack, 120)
    }

    func testTheNounMayComeLater() {
        let request = SetRequest.parse("20 reggaeton and salsa tracks, 2 minutes each, high energy", genres: genres)
        XCTAssertEqual(request.count, 20)
        XCTAssertEqual(Set(request.genres), ["Reggaeton", "Salsa"])
        XCTAssertEqual(request.secondsPerTrack, 120)
        XCTAssertEqual(request.level, 0.85)

        let dinner = SetRequest.parse("An hour of calm music for dinner")
        XCTAssertEqual(dinner.totalMinutes, 60)
        XCTAssertEqual(dinner.level, 0.2)
        XCTAssertNil(dinner.count)
    }

    func testTimes() {
        XCTAssertEqual(SetRequest.parse("set de 45 minutos de salsa", genres: genres).totalMinutes, 45)
        XCTAssertEqual(SetRequest.parse("una hora y media de musica").totalMinutes, 90)
        XCTAssertEqual(SetRequest.parse("media hora").totalMinutes, 30)
        XCTAssertEqual(SetRequest.parse("canciones de 2 minutos").secondsPerTrack, 120)
        XCTAssertEqual(SetRequest.parse("1:30 cada tema").secondsPerTrack, 90)
        XCTAssertEqual(SetRequest.parse("90 segundos por cancion").secondsPerTrack, 90)
        XCTAssertEqual(SetRequest.parse("1½ min por tema").secondsPerTrack, 90)
        XCTAssertEqual(SetRequest.parse("minuto y medio cada una, doce canciones").count, 12)
        XCTAssertEqual(SetRequest.parse("un minuto y medio cada cancion").secondsPerTrack, 90)

        let both = SetRequest.parse("un set de 30 minutos, 2 minutos cada cancion")
        XCTAssertEqual(both.totalMinutes, 30)
        XCTAssertEqual(both.secondsPerTrack, 120)
    }

    func testTempos() {
        let exact = SetRequest.parse("todo a 128 bpm")
        XCTAssertEqual(exact.minimumBPM, 124)
        XCTAssertEqual(exact.maximumBPM, 132)

        let most = SetRequest.parse("que no pase de mas de 130 bpm")
        XCTAssertNil(most.minimumBPM)
        XCTAssertEqual(most.maximumBPM, 130)

        let least = SetRequest.parse("mas de 120 bpm")
        XCTAssertEqual(least.minimumBPM, 120)
        XCTAssertNil(least.maximumBPM)

        // Two tempos need no unit; a count is not a tempo.
        let bare = SetRequest.parse("10 canciones de 95 a 105")
        XCTAssertEqual(bare.count, 10)
        XCTAssertEqual(bare.minimumBPM, 95)
        XCTAssertEqual(bare.maximumBPM, 105)
    }

    func testGenres() {
        XCTAssertEqual(SetRequest.parse("algo de tech house", genres: genres).genres, ["Tech House"])
        XCTAssertEqual(Set(SetRequest.parse("house", genres: genres).genres), ["House", "Tech House", "Deep House"])

        let without = SetRequest.parse("salsa sin reggaeton", genres: genres)
        XCTAssertEqual(without.genres, ["Salsa"])
        XCTAssertEqual(without.excludedGenres, ["Reggaeton"])

        XCTAssertEqual(SetRequest.parse("nada de regueton", genres: genres).excludedGenres, ["Reggaeton"])
        XCTAssertEqual(SetRequest.parse("que no falte salsa", genres: genres).genres, ["Salsa"])

        let missing = SetRequest.parse("trance y salsa", genres: genres)
        XCTAssertEqual(missing.genres, ["Salsa"])
        XCTAssertEqual(missing.missingGenres, ["trance"])
    }

    func testTags() {
        let request = SetRequest.parse("#boda, canciones para abrir y #fiesta", tags: ["boda", "para abrir"])
        XCTAssertEqual(Set(request.tags), ["boda", "para abrir"])
        XCTAssertEqual(request.missingTags, ["fiesta"])
    }

    func testShapeAndLevel() {
        XCTAssertEqual(SetRequest.parse("de mas a menos").shape, .falling)
        XCTAssertEqual(SetRequest.parse("con un pico al final").shape, .arc)
        XCTAssertEqual(SetRequest.parse("energia constante").shape, .steady)

        let high = SetRequest.parse("energia alta")
        XCTAssertNil(high.shape)
        XCTAssertEqual(high.level, 0.85)
        XCTAssertEqual(SetRequest.parse("musica tranquila").level, 0.2)
        // A ramp has no single level.
        XCTAssertNil(SetRequest.parse("subiendo hasta energia alta").level)

        XCTAssertTrue(SetRequest.parse("hola").isEmpty)
        XCTAssertTrue(SetRequest.parse("").isEmpty)
    }

    // MARK: - Building

    private func candidate(
        _ index: Int, of count: Int, bpm: Double = 126, genre: String? = "House", analysed: Bool = true
    ) -> SetBuilder.Candidate {
        SetBuilder.Candidate(
            track: SetCandidate(
                id: UUID(), bpm: analysed ? bpm : nil, key: MusicalKey(tonic: 0, isMinor: false),
                energy: analysed ? Double(index) / Double(max(count - 1, 1)) : nil
            ),
            duration: 240, genre: genre, isAnalysed: analysed
        )
    }

    private func energies(_ proposal: SetBuilder.Proposal, in pool: [SetBuilder.Candidate]) -> [Double] {
        proposal.ids.compactMap { id in pool.first { $0.track.id == id }?.track.energy }
    }

    func testARisingSetClimbsAcrossTheWholeRange() {
        let pool = (0..<40).map { candidate($0, of: 40) }
        var request = SetRequest()
        request.count = 8
        request.shape = .rising
        let rising = SetBuilder.build(request, from: pool.shuffled())
        let levels = energies(rising, in: pool)
        XCTAssertEqual(levels.count, 8)
        XCTAssertEqual(Set(rising.ids).count, 8)
        XCTAssertEqual(levels, levels.sorted())
        XCTAssertLessThan(levels[0], 0.15)
        XCTAssertGreaterThan(levels[7], 0.85)
        XCTAssertEqual(rising.matching, 40)
        XCTAssertEqual(rising.notes, [])

        request.shape = .falling
        let falling = energies(SetBuilder.build(request, from: pool), in: pool)
        XCTAssertEqual(falling, falling.sorted(by: >))
    }

    func testARisingSetPrefersNeighboursThatMix() {
        // Each stretch of the range has one track at the set's tempo and
        // others far from it.
        var pool: [SetBuilder.Candidate] = []
        for index in 0..<24 {
            pool.append(candidate(index, of: 24, bpm: index % 4 == 1 ? 126 : 100 + Double(index) * 3))
        }
        var request = SetRequest()
        request.count = 6
        request.shape = .rising
        let proposal = SetBuilder.build(request, from: pool)
        let tempos = proposal.ids.compactMap { id in pool.first { $0.track.id == id }?.track.bpm }
        XCTAssertEqual(tempos, [126, 126, 126, 126, 126, 126])
    }

    func testOnlyTracksThatFit() {
        var pool = (0..<10).map { candidate($0, of: 10, bpm: 120 + Double($0) * 2) }
        pool += (0..<5).map { candidate($0, of: 5, bpm: 126, genre: "Salsa") }
        pool.append(candidate(0, of: 1, analysed: false))

        var request = SetRequest()
        request.count = 12
        request.minimumBPM = 124
        request.maximumBPM = 130
        request.genres = ["house"]
        request.shape = .rising
        let proposal = SetBuilder.build(request, from: pool)
        XCTAssertEqual(proposal.ids.count, 4) // 124, 126, 128, 130
        XCTAssertEqual(proposal.notes, [.fewer(found: 4, wanted: 12)])

        // Without a tempo, the track that is not analysed fits and is reported.
        request.minimumBPM = nil
        request.maximumBPM = nil
        let wider = SetBuilder.build(request, from: pool)
        XCTAssertEqual(wider.ids.count, 10)
        XCTAssertEqual(wider.matching, 11)
        XCTAssertEqual(wider.notes, [.fewer(found: 10, wanted: 12), .notAnalysed(1)])

        request.excludedGenres = ["House"]
        request.genres = []
        XCTAssertEqual(SetBuilder.build(request, from: pool).ids.count, 5)

        // A genre the library does not have gives nothing, rather than anything.
        var missing = SetRequest()
        missing.missingGenres = ["trance"]
        XCTAssertEqual(SetBuilder.build(missing, from: pool).ids, [])
    }

    func testALevelKeepsToItsPartOfTheRange() {
        let pool = (0..<40).map { candidate($0, of: 40) }
        var request = SetRequest()
        request.count = 5
        request.level = 0.85
        let high = energies(SetBuilder.build(request, from: pool), in: pool)
        XCTAssertEqual(high.count, 5)
        XCTAssertGreaterThan(high.min() ?? 0, 0.5)

        request.level = 0.2
        let low = energies(SetBuilder.build(request, from: pool), in: pool)
        XCTAssertLessThan(low.max() ?? 1, 0.5)
    }

    func testLengthAndCount() {
        let pool = (0..<60).map { candidate($0, of: 60) }
        var request = SetRequest()
        request.totalMinutes = 30
        request.secondsPerTrack = 90
        let proposal = SetBuilder.build(request, from: pool)
        XCTAssertEqual(proposal.ids.count, 20)
        XCTAssertEqual(proposal.seconds, 1800, accuracy: 1e-6)

        XCTAssertEqual(SetBuilder.build(SetRequest(), from: pool).ids.count, SetBuilder.usualCount)
        XCTAssertEqual(SetBuilder.playSeconds(of: 240, limit: nil), 228, accuracy: 1e-9)
        XCTAssertEqual(SetBuilder.playSeconds(of: 240, limit: 90), 90, accuracy: 1e-9)
        XCTAssertEqual(SetBuilder.playSeconds(of: 60, limit: 90), 48, accuracy: 1e-9)
    }

    func testAnotherProposalIsDifferentAndRepeatable() {
        let pool = (0..<80).map { candidate($0, of: 80) }
        var request = SetRequest()
        request.count = 10
        request.shape = .rising
        let first = SetBuilder.build(request, from: pool)
        let second = SetBuilder.build(request, from: pool, variation: 1)
        XCTAssertNotEqual(first.ids, second.ids)
        XCTAssertEqual(second, SetBuilder.build(request, from: pool, variation: 1))
        let levels = energies(second, in: pool)
        XCTAssertEqual(levels, levels.sorted())
    }
}
