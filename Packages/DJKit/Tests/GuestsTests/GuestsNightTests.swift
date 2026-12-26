import Guests
import XCTest

/// Photos, the sea of lights, the quiz, the battle and the night's summary.
final class GuestsNightTests: XCTestCase {
    private let ana = "aaaaaaaa1111"
    private let luis = "bbbbbbbb2222"
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func jpeg(_ size: Int = 2_000) -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 7, count: size)
    }

    private func tracks(_ count: Int = 4) -> [GuestTrack] {
        (0..<count).map { GuestTrack(id: $0, title: "Pista \($0)", artist: "Artista") }
    }

    private func state(_ board: inout GuestBoard, guest: String, at now: Date) throws -> [String: Any] {
        let reply = board.handle(HTTPRequest(method: "GET", path: "/api/state", query: ["c": guest]), now: now)
        XCTAssertEqual(reply.status, 200)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply.body) as? [String: Any])
    }

    // MARK: - Photos

    func testParserLetsAPhotoThroughOnlyOnItsOwnPath() {
        let head = "HTTP/1.1\r\nContent-Length: 100000\r\n\r\n"
        XCTAssertEqual(HTTPParser.parse(Data("POST /api/photo?c=x \(head)".utf8)), .incomplete)
        XCTAssertEqual(HTTPParser.parse(Data("POST /api/message \(head)".utf8)), .invalid(status: 413))
        XCTAssertEqual(
            HTTPParser.parse(Data("POST /api/photo HTTP/1.1\r\nContent-Length: 600001\r\n\r\n".utf8)),
            .invalid(status: 413)
        )
    }

    func testPhotoWaitsForTheDJAndOnlyJPEGIsTaken() {
        var board = GuestBoard()
        XCTAssertEqual(board.post(photo: jpeg(), name: " Ana ", guest: ana, now: start), .accepted)
        XCTAssertEqual(board.pendingPhotos.map(\.name), ["Ana"])
        XCTAssertNotEqual(board.post(photo: Data(repeating: 1, count: 500), name: "", guest: luis, now: start), .accepted)
        XCTAssertNotEqual(board.post(photo: Data(), name: "", guest: luis, now: start), .accepted)
        XCTAssertEqual(board.pendingPhotos.count, 1)

        let taken = board.takePhoto(board.pendingPhotos[0].id)
        XCTAssertEqual(taken?.data, jpeg())
        XCTAssertTrue(board.pendingPhotos.isEmpty)
    }

    func testPhotosAreRationed() {
        var board = GuestBoard()
        XCTAssertEqual(board.post(photo: jpeg(), name: "", guest: ana, now: start), .accepted)
        // Too soon.
        XCTAssertNotEqual(board.post(photo: jpeg(), name: "", guest: ana, now: start.addingTimeInterval(5)), .accepted)
        // The queue has a limit, whoever sends.
        var now = start
        for index in 0..<40 {
            now = now.addingTimeInterval(1)
            _ = board.post(photo: jpeg(), name: "", guest: "guest\(1_000 + index)", now: now)
        }
        XCTAssertEqual(board.pendingPhotos.count, GuestBoard.maximumPendingPhotos)
    }

    func testPhotoArrivesThroughThePage() {
        var board = GuestBoard()
        let good = HTTPRequest(method: "POST", path: "/api/photo", query: ["c": ana, "name": "Ana"], body: jpeg())
        XCTAssertTrue(String(decoding: board.handle(good, now: start).body, as: UTF8.self).contains("\"ok\":true"))
        let anonymous = HTTPRequest(method: "POST", path: "/api/photo", query: ["c": "x"], body: jpeg())
        XCTAssertEqual(board.handle(anonymous, now: start).status, 400)
        XCTAssertEqual(board.pendingPhotos.count, 1)
    }

    // MARK: - Lights

    func testLightsTravelAsMillisecondsWithTheClock() throws {
        var board = GuestBoard()
        var reply = try state(&board, guest: ana, at: start)
        XCTAssertNil(reply["lights"])
        XCTAssertEqual(reply["clock"] as? Double, 1_000_000_000)

        board.lights = GuestBoard.Lights(
            beatAt: start.addingTimeInterval(-0.25), beatSeconds: 0.5, dropAt: start.addingTimeInterval(8),
            colours: [[34, 227, 255], [255, 61, 212]]
        )
        reply = try state(&board, guest: ana, at: start)
        let lights = try XCTUnwrap(reply["lights"] as? [String: Any])
        XCTAssertEqual(lights["beat"] as? Double, 999_999_750)
        XCTAssertEqual(lights["every"] as? Double, 500)
        XCTAssertEqual(lights["drop"] as? Double, 1_000_008_000)
        XCTAssertEqual((lights["colours"] as? [[Int]])?.count, 2)
    }

    // MARK: - Quiz

    func testQuizScoresFastRightAnswersAndHidesWhatPlays() throws {
        var board = GuestBoard()
        board.nowPlaying = "Pista 2 · Artista"
        board.startQuiz(options: tracks(), correct: 2, now: start)

        var reply = try state(&board, guest: ana, at: start.addingTimeInterval(1))
        XCTAssertNil(reply["now"], "the title would give the answer away")
        var quiz = try XCTUnwrap(reply["quiz"] as? [String: Any])
        XCTAssertEqual((quiz["options"] as? [Any])?.count, 4)
        XCTAssertNil(quiz["correct"])

        XCTAssertEqual(board.answer(option: 2, name: "Ana", guest: ana, now: start.addingTimeInterval(2)), .accepted)
        XCTAssertEqual(board.answer(option: 2, name: "Luis", guest: luis, now: start.addingTimeInterval(15)), .accepted)
        XCTAssertEqual(board.answer(option: 1, name: "Eva", guest: "cccccccc3333", now: start.addingTimeInterval(3)), .accepted)
        // One answer each.
        XCTAssertNotEqual(board.answer(option: 0, name: "Ana", guest: ana, now: start.addingTimeInterval(4)), .accepted)

        XCTAssertEqual(board.scoreboard.map(\.name), ["Ana", "Luis"])
        XCTAssertEqual(board.scoreboard.map(\.points), [950, 625])

        // Time up: the answer shows, and what plays is no longer a secret.
        let later = start.addingTimeInterval(GuestBoard.quizSeconds + 1)
        XCTAssertEqual(board.quizPhase(now: later), .reveal)
        XCTAssertNotEqual(board.answer(option: 2, name: "Tarde", guest: "dddddddd4444", now: later), .accepted)
        reply = try state(&board, guest: luis, at: later)
        XCTAssertEqual(reply["now"] as? String, "Pista 2 · Artista")
        quiz = try XCTUnwrap(reply["quiz"] as? [String: Any])
        XCTAssertEqual(quiz["correct"] as? Int, 2)
        XCTAssertEqual(quiz["points"] as? Int, 625)
        XCTAssertEqual((quiz["scores"] as? [Any])?.count, 2)

        XCTAssertNil(board.quizPhase(now: later.addingTimeInterval(GuestBoard.revealSeconds)))
        // Scores add up over rounds.
        board.startQuiz(options: tracks(), correct: 0, now: later)
        XCTAssertEqual(board.answer(option: 0, name: "Luis", guest: luis, now: later), .accepted)
        XCTAssertEqual(board.scoreboard.first, GuestBoard.Score(name: "Luis", points: 1_625))
    }

    func testQuizNeedsSensibleOptions() {
        var board = GuestBoard()
        board.startQuiz(options: tracks(1), correct: 0, now: start)
        XCTAssertNil(board.quiz)
        board.startQuiz(options: tracks(), correct: 9, now: start)
        XCTAssertNil(board.quiz)
        XCTAssertNotEqual(board.answer(option: 0, name: "", guest: ana, now: start), .accepted)
    }

    // MARK: - Battle

    func testBattleIsAVoteBetweenSides() throws {
        var board = GuestBoard()
        board.openBattle(sides: ["Solo uno"])
        XCTAssertNil(board.poll)
        board.openBattle(sides: ["Novios", "Padrinos"])
        XCTAssertEqual(board.poll?.isBattle, true)
        XCTAssertEqual(board.vote(option: 1, guest: ana), .accepted)
        XCTAssertEqual(board.vote(option: 1, guest: luis), .accepted)
        XCTAssertEqual(board.vote(option: 0, guest: luis), .accepted)
        XCTAssertEqual(board.poll?.votes, [1, 1])
        let reply = try state(&board, guest: ana, at: start)
        XCTAssertEqual(reply["battle"] as? Bool, true)
        XCTAssertEqual(board.closePoll()?.title, "Novios")
    }

    // MARK: - The night's summary

    func testMemoryIsClosedUntilTheDJSharesIt() throws {
        var board = GuestBoard()
        board.setCatalogue(tracks())
        board.eventTitle = "Boda"
        XCTAssertEqual(board.request(track: 1, guest: ana), .accepted)
        XCTAssertEqual(board.request(track: 1, guest: luis), .accepted)
        XCTAssertEqual(board.request(track: 3, guest: luis), .accepted)
        board.clearRequest(1)
        board.memory.played = ["Pista 0 · Artista", "Pista 1 · Artista"]
        board.memory.messages = ["¡Vivan los novios! — Ana"]
        board.memory.photoCount = 3

        let page = HTTPRequest(method: "GET", path: "/recuerdo")
        let data = HTTPRequest(method: "GET", path: "/api/memory")
        XCTAssertEqual(board.handle(page, now: start).status, 404)
        XCTAssertEqual(board.handle(data, now: start).status, 404)

        board.sharesMemory = true
        XCTAssertEqual(board.handle(page, now: start).contentType, "text/html; charset=utf-8")
        let reply = board.handle(data, now: start)
        let memory = try XCTUnwrap(JSONSerialization.jsonObject(with: reply.body) as? [String: Any])
        XCTAssertEqual(memory["title"] as? String, "Boda")
        XCTAssertEqual(memory["played"] as? [String], ["Pista 0 · Artista", "Pista 1 · Artista"])
        XCTAssertEqual(memory["photos"] as? Int, 3)
        // Cleared requests still count for the night.
        let requested = try XCTUnwrap(memory["requested"] as? [[String: Any]])
        XCTAssertEqual(requested.first?["name"] as? String, "Pista 1 · Artista")
        XCTAssertEqual(requested.first?["points"] as? Int, 2)
        XCTAssertEqual(requested.count, 2)
    }

    func testPagesAreSelfContained() {
        var board = GuestBoard()
        board.sharesMemory = true
        for path in ["/", "/recuerdo"] {
            let reply = board.handle(HTTPRequest(method: "GET", path: path), now: start)
            let page = String(decoding: reply.body, as: UTF8.self)
            XCTAssertFalse(page.contains("https://"), path)
            XCTAssertFalse(page.contains("innerHTML"), path)
            XCTAssertTrue(String(decoding: reply.serialized(), as: UTF8.self).contains("default-src 'none'"))
        }
    }

    // MARK: - Singing along

    func testTheWordsReachThePhonesWhileTheRoomSings() throws {
        var board = GuestBoard()
        XCTAssertNil(try state(&board, guest: ana, at: start)["sing"])

        board.sing = GuestBoard.Sing(line: "Voy a reír", next: "Voy a bailar", nextAt: start.addingTimeInterval(3))
        let words = try XCTUnwrap(try state(&board, guest: ana, at: start)["sing"] as? [String: Any])
        XCTAssertEqual(words["line"] as? String, "Voy a reír")
        XCTAssertEqual(words["next"] as? String, "Voy a bailar")
        // On the cabin's clock, three seconds after the one in the same answer.
        let clock = try XCTUnwrap(try state(&board, guest: ana, at: start)["clock"] as? Double)
        XCTAssertEqual(try XCTUnwrap(words["at"] as? Double) - clock, 3_000, accuracy: 1)

        board.sing = nil
        XCTAssertNil(try state(&board, guest: ana, at: start)["sing"])
    }

    func testTheBestSingAlongIsPartOfTheMemory() throws {
        var board = GuestBoard()
        board.sharesMemory = true
        let request = HTTPRequest(method: "GET", path: "/api/memory")
        var memory = try XCTUnwrap(JSONSerialization.jsonObject(with: board.handle(request, now: start).body) as? [String: Any])
        XCTAssertNil(memory["chorus"])

        board.memory.chorusPoints = 87
        board.memory.chorusTitle = "Vivir mi vida"
        memory = try XCTUnwrap(JSONSerialization.jsonObject(with: board.handle(request, now: start).body) as? [String: Any])
        let chorus = try XCTUnwrap(memory["chorus"] as? [String: Any])
        XCTAssertEqual(chorus["points"] as? Int, 87)
        XCTAssertEqual(chorus["name"] as? String, "Vivir mi vida")
    }
}
