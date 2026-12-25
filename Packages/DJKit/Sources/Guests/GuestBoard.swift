import Foundation

/// A track as guests see it: a number, never a file or an internal identifier.
public struct GuestTrack: Equatable, Sendable, Codable {
    public var id: Int
    public var title: String
    public var artist: String

    public init(id: Int, title: String, artist: String) {
        self.id = id
        self.title = title
        self.artist = artist
    }
}

/// What the guests have asked for, voted and written, and the rules that keep
/// it fair: a few requests each, one vote each, short messages that the DJ
/// approves before anyone sees them.
public struct GuestBoard: Sendable {
    public struct Request: Equatable, Sendable, Identifiable {
        public var track: GuestTrack
        public var count: Int
        public var id: Int { track.id }
    }

    public struct Message: Equatable, Sendable, Identifiable {
        public var id: Int
        public var name: String
        public var text: String
    }

    public struct Poll: Equatable, Sendable {
        public var options: [GuestTrack]
        public var votes: [Int]

        /// The option with most votes; the first of them in a tie. `nil`
        /// without options.
        public var winner: GuestTrack? {
            guard let most = votes.max(), let index = votes.firstIndex(of: most) else { return nil }
            return options[index]
        }
    }

    public static let requestsPerGuest = 5
    public static let maximumRequests = 100
    public static let maximumPendingMessages = 30
    public static let messageLength = 80
    public static let nameLength = 20
    public static let secondsBetweenMessages = 20.0
    public static let maximumGuests = 500
    public static let searchLimit = 30

    public var eventTitle = ""
    public var nowPlaying: String?
    public private(set) var catalogue: [GuestTrack] = []
    public private(set) var requests: [Request] = []
    public private(set) var pendingMessages: [Message] = []
    public private(set) var poll: Poll?

    private var searchKeys: [String] = []
    private var requestsByGuest: [String: Set<Int>] = [:]
    private var votesByGuest: [String: Int] = [:]
    private var lastMessage: [String: Date] = [:]
    private var guests: Set<String> = []
    private var nextMessageID = 1

    public init() {}

    // MARK: - The DJ's side

    public mutating func setCatalogue(_ tracks: [GuestTrack]) {
        catalogue = tracks
        searchKeys = tracks.map { Self.folded($0.title + " " + $0.artist) }
    }

    /// Takes a request off the list, e.g. once it has been played.
    public mutating func clearRequest(_ id: Int) {
        requests.removeAll { $0.id == id }
    }

    public mutating func openPoll(options: [GuestTrack]) {
        poll = options.isEmpty ? nil : Poll(options: options, votes: Array(repeating: 0, count: options.count))
        votesByGuest = [:]
    }

    /// Ends the vote and says what won.
    @discardableResult
    public mutating func closePoll() -> GuestTrack? {
        let winner = poll?.winner
        poll = nil
        votesByGuest = [:]
        return winner
    }

    /// Removes a message from the queue and returns it, to show or to drop.
    @discardableResult
    public mutating func takeMessage(_ id: Int) -> Message? {
        guard let index = pendingMessages.firstIndex(where: { $0.id == id }) else { return nil }
        return pendingMessages.remove(at: index)
    }

    // MARK: - The guests' side

    public enum Outcome: Equatable, Sendable {
        case accepted
        case refused(String)
    }

    /// Tracks whose title or artist contains `text`, ignoring case and accents.
    public func search(_ text: String) -> [GuestTrack] {
        let wanted = Self.folded(String(text.prefix(60))).trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return Array(catalogue.prefix(Self.searchLimit)) }
        var found: [GuestTrack] = []
        for (index, key) in searchKeys.enumerated() where key.contains(wanted) {
            found.append(catalogue[index])
            if found.count == Self.searchLimit { break }
        }
        return found
    }

    public mutating func request(track id: Int, guest: String) -> Outcome {
        guard admit(guest) else { return .refused("Hay demasiada gente conectada. Prueba más tarde.") }
        guard let track = catalogue.first(where: { $0.id == id }) else {
            return .refused("Esa canción ya no está en la lista.")
        }
        var mine = requestsByGuest[guest] ?? []
        guard !mine.contains(id) else { return .refused("Ya la habías pedido.") }
        guard mine.count < Self.requestsPerGuest else {
            return .refused("Ya pediste \(Self.requestsPerGuest) canciones. ¡Deja algo para los demás!")
        }
        if let index = requests.firstIndex(where: { $0.id == id }) {
            requests[index].count += 1
        } else {
            guard requests.count < Self.maximumRequests else { return .refused("La lista de peticiones está llena.") }
            requests.append(Request(track: track, count: 1))
        }
        // Most wanted first; equal counts keep the order they arrived in.
        requests.sort { $0.count > $1.count }
        mine.insert(id)
        requestsByGuest[guest] = mine
        return .accepted
    }

    public mutating func vote(option: Int, guest: String) -> Outcome {
        guard admit(guest) else { return .refused("Hay demasiada gente conectada. Prueba más tarde.") }
        guard var current = poll else { return .refused("Ahora no hay votación.") }
        guard current.options.indices.contains(option) else { return .refused("Esa opción no existe.") }
        // Changing your mind moves your vote; it never adds one.
        if let previous = votesByGuest[guest], current.votes.indices.contains(previous) {
            current.votes[previous] = max(current.votes[previous] - 1, 0)
        }
        current.votes[option] += 1
        votesByGuest[guest] = option
        poll = current
        return .accepted
    }

    public mutating func post(message: String, name: String, guest: String, now: Date) -> Outcome {
        guard admit(guest) else { return .refused("Hay demasiada gente conectada. Prueba más tarde.") }
        let text = Self.cleaned(message, limit: Self.messageLength)
        guard !text.isEmpty else { return .refused("Escribe algo primero.") }
        if let last = lastMessage[guest], now.timeIntervalSince(last) < Self.secondsBetweenMessages {
            return .refused("Espera un momento antes de mandar otro mensaje.")
        }
        guard pendingMessages.count < Self.maximumPendingMessages else {
            return .refused("Hay muchos mensajes en cola. Prueba en un rato.")
        }
        lastMessage[guest] = now
        pendingMessages.append(Message(
            id: nextMessageID, name: Self.cleaned(name, limit: Self.nameLength), text: text
        ))
        nextMessageID += 1
        return .accepted
    }

    /// Whether `guest` may take part: a plausible identifier, and room left.
    private mutating func admit(_ guest: String) -> Bool {
        guard Self.isValid(guest: guest) else { return false }
        if guests.contains(guest) { return true }
        guard guests.count < Self.maximumGuests else { return false }
        guests.insert(guest)
        return true
    }

    public static func isValid(guest: String) -> Bool {
        (8...40).contains(guest.utf8.count) && guest.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
        }
    }

    /// One line of printable text, trimmed to `limit` characters.
    static func cleaned(_ text: String, limit: Int) -> String {
        let printable = text.unicodeScalars.map { scalar -> Character in
            CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
                ? " " : Character(scalar)
        }
        let joined = String(printable).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return String(joined.prefix(limit))
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: - Answering the page

    private struct StateReply: Encodable {
        struct Option: Encodable {
            var title: String
            var artist: String
            var votes: Int
        }

        var title: String
        var now: String?
        var poll: [Option]?
        var voted: Int?
        var requested: [Int]
    }

    private struct SearchReply: Encodable {
        var tracks: [GuestTrack]
    }

    private struct OutcomeReply: Encodable {
        var ok: Bool
        var error: String?
    }

    private struct Submission: Decodable {
        var c: String
        var track: Int?
        var option: Int?
        var name: String?
        var text: String?
    }

    private static func json<Value: Encodable>(_ value: Value, status: Int = 200) -> HTTPResponse {
        let body = (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, contentType: "application/json; charset=utf-8", body: body)
    }

    private static func reply(_ outcome: Outcome) -> HTTPResponse {
        switch outcome {
        case .accepted: json(OutcomeReply(ok: true, error: nil))
        case .refused(let reason): json(OutcomeReply(ok: false, error: reason))
        }
    }

    /// Answers one request from the party page.
    public mutating func handle(_ request: HTTPRequest, now: Date) -> HTTPResponse {
        switch (request.method, request.path) {
        case ("GET", "/"):
            return HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: Data(GuestPage.html.utf8))

        case ("GET", "/api/state"):
            let guest = request.query["c"] ?? ""
            let options = poll.map { current in
                zip(current.options, current.votes).map {
                    StateReply.Option(title: $0.title, artist: $0.artist, votes: $1)
                }
            }
            return Self.json(StateReply(
                title: eventTitle, now: nowPlaying, poll: options,
                voted: poll == nil ? nil : votesByGuest[guest],
                requested: (requestsByGuest[guest] ?? []).sorted()
            ))

        case ("GET", "/api/search"):
            return Self.json(SearchReply(tracks: search(request.query["q"] ?? "")))

        case ("POST", "/api/request"), ("POST", "/api/vote"), ("POST", "/api/message"):
            guard let sent = try? JSONDecoder().decode(Submission.self, from: request.body) else {
                return .text(400, "Petición no válida.")
            }
            guard Self.isValid(guest: sent.c) else { return .text(400, "Petición no válida.") }
            switch request.path {
            case "/api/request":
                guard let track = sent.track else { return .text(400, "Petición no válida.") }
                return Self.reply(self.request(track: track, guest: sent.c))
            case "/api/vote":
                guard let option = sent.option else { return .text(400, "Petición no válida.") }
                return Self.reply(vote(option: option, guest: sent.c))
            default:
                return Self.reply(post(message: sent.text ?? "", name: sent.name ?? "", guest: sent.c, now: now))
            }

        case (_, "/"), (_, "/api/state"), (_, "/api/search"), (_, "/api/request"), (_, "/api/vote"),
             (_, "/api/message"):
            return .text(405, "Método no permitido.")

        default:
            return .text(404, "No existe.")
        }
    }
}
