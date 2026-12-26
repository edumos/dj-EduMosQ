import Guests
import XCTest

final class GuestsTests: XCTestCase {
    private func data(_ text: String) -> Data { Data(text.utf8) }

    // MARK: - HTTP

    func testParsesAGetWithAQuery() {
        let result = HTTPParser.parse(data("GET /api/search?q=la+vida%20loca&x= HTTP/1.1\r\nHost: a\r\n\r\n"))
        XCTAssertEqual(result, .request(HTTPRequest(
            method: "GET", path: "/api/search", query: ["q": "la vida loca", "x": ""]
        )))
    }

    func testWaitsForTheWholeBody() {
        let head = "POST /api/vote HTTP/1.1\r\nContent-Length: 10\r\n\r\n"
        XCTAssertEqual(HTTPParser.parse(data("POST /api/vote HTTP/1.1\r\nContent-Le")), .incomplete)
        XCTAssertEqual(HTTPParser.parse(data(head + "12345")), .incomplete)
        XCTAssertEqual(
            HTTPParser.parse(data(head + "1234567890EXTRA")),
            .request(HTTPRequest(method: "POST", path: "/api/vote", body: data("1234567890")))
        )
    }

    func testRefusesWhatItShouldNotAccept() {
        XCTAssertEqual(HTTPParser.parse(data("DELETE / HTTP/1.1\r\n\r\n")), .invalid(status: 405))
        XCTAssertEqual(HTTPParser.parse(data("GET nothing HTTP/1.1\r\n\r\n")), .invalid(status: 400))
        XCTAssertEqual(HTTPParser.parse(data("GARBAGE\r\n\r\n")), .invalid(status: 400))
        XCTAssertEqual(
            HTTPParser.parse(data("POST /api/vote HTTP/1.1\r\nContent-Length: 999999\r\n\r\n")),
            .invalid(status: 413)
        )
        XCTAssertEqual(
            HTTPParser.parse(data("POST /api/vote HTTP/1.1\r\nContent-Length: -4\r\n\r\n")),
            .invalid(status: 400)
        )
        XCTAssertEqual(
            HTTPParser.parse(data("POST /api/vote HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n")),
            .invalid(status: 400)
        )
        // Headers that never end are cut off.
        let endless = Data(repeating: 65, count: HTTPParser.maximumBytes + 1)
        XCTAssertEqual(HTTPParser.parse(endless), .invalid(status: 413))
    }

    func testResponseCarriesItsSafetyHeaders() throws {
        let sent = HTTPResponse.text(404, "No existe.").serialized()
        let text = try XCTUnwrap(String(data: sent, encoding: .utf8))
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        XCTAssertTrue(text.contains("Content-Length: 10\r\n"))
        XCTAssertTrue(text.contains("Connection: close\r\n"))
        XCTAssertTrue(text.contains("X-Content-Type-Options: nosniff\r\n"))
        XCTAssertTrue(text.contains("Content-Security-Policy: default-src 'none'"))
        XCTAssertTrue(text.hasSuffix("\r\n\r\nNo existe."))
    }

    // MARK: - The board

    private func board() -> GuestBoard {
        var board = GuestBoard()
        board.setCatalogue([
            GuestTrack(id: 0, title: "Canción del Mar", artist: "Los Ángeles"),
            GuestTrack(id: 1, title: "Noche Larga", artist: "Sol y Luna"),
            GuestTrack(id: 2, title: "Bailando", artist: "La Banda"),
        ])
        return board
    }

    private let ana = "anaanaana1"
    private let luis = "luisluis22"

    func testSearchIgnoresCaseAndAccents() {
        let board = board()
        XCTAssertEqual(board.search("cancion").map(\.id), [0])
        XCTAssertEqual(board.search("ANGELES").map(\.id), [0])
        XCTAssertEqual(board.search("la").map(\.id), [1, 2]) // "Larga", "Bailando"/"La Banda"
        XCTAssertEqual(board.search("").count, 3)
        XCTAssertEqual(board.search("zzz"), [])
    }

    func testRequestsAreCountedAndLimited() {
        var board = board()
        XCTAssertEqual(board.request(track: 1, guest: ana), .accepted)
        XCTAssertEqual(board.request(track: 2, guest: ana), .accepted)
        XCTAssertEqual(board.request(track: 2, guest: luis), .accepted)
        XCTAssertEqual(board.requests.map(\.id), [2, 1]) // most wanted first
        XCTAssertEqual(board.requests.first?.count, 2)

        // Asking twice for the same track does not count twice.
        XCTAssertNotEqual(board.request(track: 2, guest: ana), .accepted)
        XCTAssertEqual(board.requests.first?.count, 2)
        XCTAssertNotEqual(board.request(track: 99, guest: ana), .accepted)
        XCTAssertNotEqual(board.request(track: 1, guest: "x"), .accepted) // not a real guest id
        XCTAssertNotEqual(board.request(track: 1, guest: "<script>alert(1)</script>"), .accepted)

        board.clearRequest(2)
        XCTAssertEqual(board.requests.map(\.id), [1])
    }

    func testAGuestCannotAskForEverything() {
        var board = GuestBoard()
        board.setCatalogue((0..<10).map { GuestTrack(id: $0, title: "Pista \($0)", artist: "") })
        for track in 0..<GuestBoard.requestsPerGuest {
            XCTAssertEqual(board.request(track: track, guest: ana), .accepted)
        }
        XCTAssertNotEqual(board.request(track: 9, guest: ana), .accepted)
        XCTAssertEqual(board.requests.count, GuestBoard.requestsPerGuest)
    }

    func testOneVoteEachAndItCanMove() {
        var board = board()
        XCTAssertNotEqual(board.vote(option: 0, guest: ana), .accepted) // nothing to vote on
        board.openPoll(options: board.catalogue)
        XCTAssertEqual(board.vote(option: 0, guest: ana), .accepted)
        XCTAssertEqual(board.vote(option: 0, guest: ana), .accepted) // again: still one vote
        XCTAssertEqual(board.vote(option: 2, guest: luis), .accepted)
        XCTAssertEqual(board.poll?.votes, [1, 0, 1])
        XCTAssertEqual(board.vote(option: 2, guest: ana), .accepted) // changes her mind
        XCTAssertEqual(board.poll?.votes, [0, 0, 2])
        XCTAssertNotEqual(board.vote(option: 7, guest: ana), .accepted)
        XCTAssertEqual(board.closePoll()?.id, 2)
        XCTAssertNil(board.poll)
    }

    func testMessagesAreCleanedQueuedAndPaced() {
        var board = board()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(
            board.post(message: "  ¡Feliz\ncumple,\tAna!  ", name: " Luis ", guest: luis, now: start), .accepted
        )
        XCTAssertEqual(board.pendingMessages.map(\.text), ["¡Feliz cumple, Ana!"])
        XCTAssertEqual(board.pendingMessages.first?.name, "Luis")

        // Too soon for another one, and empty ones are refused.
        XCTAssertNotEqual(board.post(message: "otra", name: "", guest: luis, now: start.addingTimeInterval(5)), .accepted)
        XCTAssertNotEqual(board.post(message: "   ", name: "", guest: ana, now: start), .accepted)
        XCTAssertEqual(board.post(message: "otra", name: "", guest: luis, now: start.addingTimeInterval(30)), .accepted)

        let long = String(repeating: "a", count: 500)
        XCTAssertEqual(board.post(message: long, name: long, guest: ana, now: start), .accepted)
        XCTAssertEqual(board.pendingMessages.last?.text.count, GuestBoard.messageLength)
        XCTAssertEqual(board.pendingMessages.last?.name.count, GuestBoard.nameLength)

        let first = board.pendingMessages[0].id
        XCTAssertEqual(board.takeMessage(first)?.text, "¡Feliz cumple, Ana!")
        XCTAssertNil(board.takeMessage(first))
        XCTAssertEqual(board.pendingMessages.count, 2)
    }

    // MARK: - Over HTTP

    private func json(_ response: HTTPResponse) throws -> [String: Any] {
        XCTAssertEqual(response.status, 200)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
    }

    func testServesThePageAndTheState() throws {
        var board = board()
        board.eventTitle = "Cumple de Ana"
        board.nowPlaying = "Bailando"
        let now = Date()

        let page = board.handle(HTTPRequest(method: "GET", path: "/"), now: now)
        XCTAssertEqual(page.status, 200)
        XCTAssertTrue(page.contentType.hasPrefix("text/html"))
        // The page is the same for everyone: nothing of the event is baked into it.
        XCTAssertFalse(String(decoding: page.body, as: UTF8.self).contains("Cumple de Ana"))

        _ = board.request(track: 1, guest: ana)
        board.openPoll(options: Array(board.catalogue.prefix(2)))
        _ = board.vote(option: 1, guest: ana)
        let state = try json(board.handle(
            HTTPRequest(method: "GET", path: "/api/state", query: ["c": ana]), now: now
        ))
        XCTAssertEqual(state["title"] as? String, "Cumple de Ana")
        XCTAssertEqual(state["now"] as? String, "Bailando")
        XCTAssertEqual(state["voted"] as? Int, 1)
        XCTAssertEqual(state["requested"] as? [Int], [1])
        XCTAssertEqual((state["poll"] as? [[String: Any]])?.count, 2)

        let found = try json(board.handle(
            HTTPRequest(method: "GET", path: "/api/search", query: ["q": "noche"]), now: now
        ))
        XCTAssertEqual((found["tracks"] as? [[String: Any]])?.first?["title"] as? String, "Noche Larga")
    }

    func testPostsAndBadRequests() throws {
        var board = board()
        let now = Date()
        func post(_ path: String, _ body: String) -> HTTPResponse {
            board.handle(HTTPRequest(method: "POST", path: path, body: data(body)), now: now)
        }

        XCTAssertEqual(try json(post("/api/request", #"{"c":"anaanaana1","track":2}"#))["ok"] as? Bool, true)
        XCTAssertEqual(board.requests.map(\.id), [2])
        let refused = try json(post("/api/request", #"{"c":"anaanaana1","track":2}"#))
        XCTAssertEqual(refused["ok"] as? Bool, false)
        XCTAssertNotNil(refused["error"] as? String)

        XCTAssertEqual(try json(post("/api/message", #"{"c":"anaanaana1","name":"Ana","text":"hola"}"#))["ok"] as? Bool, true)
        XCTAssertEqual(board.pendingMessages.count, 1)

        XCTAssertEqual(post("/api/request", "not json").status, 400)
        XCTAssertEqual(post("/api/request", #"{"c":"x","track":2}"#).status, 400)
        XCTAssertEqual(post("/api/vote", #"{"c":"anaanaana1"}"#).status, 400)
        XCTAssertEqual(post("/", "").status, 405)
        XCTAssertEqual(post("/etc/passwd", "").status, 404)
        XCTAssertEqual(board.handle(HTTPRequest(method: "GET", path: "/api/request"), now: now).status, 405)
        XCTAssertEqual(board.handle(HTTPRequest(method: "GET", path: "/../secret"), now: now).status, 404)
    }

    func testPagesCarryTheirEnglish() {
        var board = board()
        board.sharesMemory = true
        for path in ["/", "/recuerdo"] {
            let page = String(decoding: board.handle(HTTPRequest(method: "GET", path: path), now: Date()).body, as: UTF8.self)
            XCTAssertFalse(page.contains("/*WORDS*/"), path)
            XCTAssertTrue(page.contains("var EN = {"), path)
            XCTAssertTrue(page.contains("function t(text)"), path)
            // Nothing in the words may close the script early.
            XCTAssertEqual(page.components(separatedBy: "</script>").count, 2, path)
        }
        // What the booth answers has its English too.
        XCTAssertNotNil(GuestWords.english["Ahora no hay votación."])
        XCTAssertNotNil(GuestWords.english["Pide una canción"])
    }
}
