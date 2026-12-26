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

        public init(id: Int, name: String, text: String) {
            self.id = id
            self.name = name
            self.text = text
        }
    }

    /// A photo a guest sent for the big screen, waiting for the DJ.
    public struct Photo: Equatable, Sendable, Identifiable {
        public var id: Int
        public var name: String
        /// JPEG, as it arrived. Decode it before trusting it.
        public var data: Data
    }

    /// What the phones need to light up in time with the music.
    public struct Lights: Equatable, Sendable {
        /// A moment at which a beat falls; `nil` when nothing with a beat is playing.
        public var beatAt: Date?
        /// Seconds from one beat to the next, as it sounds now.
        public var beatSeconds: Double
        /// When the next full-energy part starts, if one is near.
        public var dropAt: Date?
        /// Colours to alternate, as red, green and blue from 0 to 255.
        public var colours: [[Int]]

        public init(beatAt: Date? = nil, beatSeconds: Double = 0, dropAt: Date? = nil, colours: [[Int]] = []) {
            self.beatAt = beatAt
            self.beatSeconds = beatSeconds
            self.dropAt = dropAt
            self.colours = colours
        }
    }

    /// A round of "name that tune": which of these is playing?
    public struct Quiz: Equatable, Sendable {
        public var options: [GuestTrack]
        public var correct: Int
        public var start: Date
        /// What each guest chose.
        public var answers: [String: Int] = [:]
        /// Points each guest won in this round.
        public var points: [String: Int] = [:]
    }

    public enum QuizPhase: Equatable, Sendable {
        /// Guests can answer; seconds left.
        case open(remaining: Double)
        /// Time is up: the answer and the scores are on show.
        case reveal
    }

    public struct Score: Equatable, Sendable, Codable {
        public var name: String
        public var points: Int

        public init(name: String, points: Int) {
            self.name = name
            self.points = points
        }
    }

    /// The night so far, for the page guests take home.
    public struct Memory: Equatable, Sendable {
        /// Tracks in the order they were played, "Title · Artist".
        public var played: [String] = []
        /// Messages that went up on the screen.
        public var messages: [String] = []
        /// How many photos can be fetched, as /photo/0, /photo/1…
        public var photoCount = 0
        /// The loudest sing-along of the night, 0…100, and the track it was on.
        public var chorusPoints: Int?
        public var chorusTitle: String?

        public init() {}
    }

    /// The words the room is singing right now, for the phones to show.
    public struct Sing: Equatable, Sendable {
        public var line: String
        public var next: String?
        /// When `next` takes over.
        public var nextAt: Date?

        public init(line: String, next: String?, nextAt: Date?) {
            self.line = line
            self.next = next
            self.nextAt = nextAt
        }
    }

    public struct Poll: Equatable, Sendable {
        public var options: [GuestTrack]
        public var votes: [Int]
        /// A vote between two sides (a dance battle) rather than between tracks.
        public var isBattle = false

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
    public static let maximumPendingPhotos = 12
    public static let photosPerGuest = 8
    public static let secondsBetweenPhotos = 20.0
    public static let quizSeconds = 20.0
    public static let revealSeconds = 12.0
    public static let scoreboardSize = 5
    public static let memoryListSize = 200

    public var eventTitle = ""
    public var nowPlaying: String?
    public private(set) var catalogue: [GuestTrack] = []
    public private(set) var requests: [Request] = []
    public private(set) var pendingMessages: [Message] = []
    public private(set) var poll: Poll?
    public private(set) var pendingPhotos: [Photo] = []
    /// Set while the phones should glow with the music.
    public var lights: Lights?
    /// Set while the crowd is singing and the track has its words.
    public var sing: Sing?
    public private(set) var quiz: Quiz?
    /// When on, anyone on the wifi can open the page with the night's summary.
    public var sharesMemory = false
    public var memory = Memory()

    private var searchKeys: [String] = []
    private var requestsByGuest: [String: Set<Int>] = [:]
    private var votesByGuest: [String: Int] = [:]
    private var lastMessage: [String: Date] = [:]
    private var guests: Set<String> = []
    private var nextMessageID = 1
    private var nextPhotoID = 1
    private var photosByGuest: [String: Int] = [:]
    private var lastPhoto: [String: Date] = [:]
    private var scores: [String: Int] = [:]
    private var names: [String: String] = [:]
    /// Every request made tonight, by "Title · Artist", also after the DJ cleared it.
    private var requestTotals: [String: Int] = [:]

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

    /// Opens a vote between sides, e.g. the two teams of a dance battle.
    public mutating func openBattle(sides: [String]) {
        let cleaned = sides.map { Self.cleaned($0, limit: Self.nameLength) }.filter { !$0.isEmpty }
        guard cleaned.count >= 2 else { return }
        let options = cleaned.enumerated().map { GuestTrack(id: -1 - $0, title: $1, artist: "") }
        poll = Poll(options: options, votes: Array(repeating: 0, count: options.count), isBattle: true)
        votesByGuest = [:]
    }

    @discardableResult
    public mutating func takePhoto(_ id: Int) -> Photo? {
        guard let index = pendingPhotos.firstIndex(where: { $0.id == id }) else { return nil }
        return pendingPhotos.remove(at: index)
    }

    /// Starts a round. `correct` is the position in `options` of the track
    /// that is playing.
    public mutating func startQuiz(options: [GuestTrack], correct: Int, now: Date) {
        guard options.count >= 2, options.indices.contains(correct) else { return }
        quiz = Quiz(options: options, correct: correct, start: now)
    }

    public mutating func endQuiz() {
        quiz = nil
    }

    public mutating func resetScores() {
        scores = [:]
    }

    /// Where the round is at `now`; `nil` when there is none, or it is over.
    public func quizPhase(now: Date) -> QuizPhase? {
        guard let quiz else { return nil }
        let elapsed = now.timeIntervalSince(quiz.start)
        if elapsed < Self.quizSeconds { return .open(remaining: Self.quizSeconds - max(elapsed, 0)) }
        if elapsed < Self.quizSeconds + Self.revealSeconds { return .reveal }
        return nil
    }

    /// The best players of the night, best first; ties in alphabetical order.
    public var scoreboard: [Score] {
        scores.filter { $0.value > 0 }
            .map { Score(name: names[$0.key] ?? Self.defaultName(for: $0.key), points: $0.value) }
            .sorted { $0.points != $1.points ? $0.points > $1.points : $0.name < $1.name }
    }

    /// The most requested tracks of the night, most wanted first.
    public var mostRequested: [Score] {
        requestTotals.map { Score(name: $0.key, points: $0.value) }
            .sorted { $0.points != $1.points ? $0.points > $1.points : $0.name < $1.name }
    }

    private static func defaultName(for guest: String) -> String {
        "Invitado " + guest.suffix(4).uppercased()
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
        let label = track.artist.isEmpty ? track.title : "\(track.title) · \(track.artist)"
        requestTotals[label, default: 0] += 1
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

    /// Takes a photo for the DJ to look at. Nothing is shown until approved.
    public mutating func post(photo: Data, name: String, guest: String, now: Date) -> Outcome {
        guard admit(guest) else { return .refused("Hay demasiada gente conectada. Prueba más tarde.") }
        // A JPEG starts with these three bytes; anything else is not a photo from the page.
        guard photo.count > 100, photo.count <= HTTPParser.maximumPhotoBytes,
              photo.prefix(3).elementsEqual([0xFF, 0xD8, 0xFF])
        else { return .refused("Esa foto no se puede usar.") }
        if let last = lastPhoto[guest], now.timeIntervalSince(last) < Self.secondsBetweenPhotos {
            return .refused("Espera un momento antes de mandar otra foto.")
        }
        guard photosByGuest[guest, default: 0] < Self.photosPerGuest else {
            return .refused("Ya mandaste \(Self.photosPerGuest) fotos. ¡Deja sitio a los demás!")
        }
        guard pendingPhotos.count < Self.maximumPendingPhotos else {
            return .refused("Hay muchas fotos en cola. Prueba en un rato.")
        }
        lastPhoto[guest] = now
        photosByGuest[guest, default: 0] += 1
        remember(name: name, of: guest)
        pendingPhotos.append(Photo(id: nextPhotoID, name: Self.cleaned(name, limit: Self.nameLength), data: photo))
        nextPhotoID += 1
        return .accepted
    }

    /// One answer per guest and round. The faster a right answer, the more it scores.
    public mutating func answer(option: Int, name: String, guest: String, now: Date) -> Outcome {
        guard admit(guest) else { return .refused("Hay demasiada gente conectada. Prueba más tarde.") }
        guard var round = quiz, case .open(let remaining)? = quizPhase(now: now) else {
            return .refused("Ahora no hay ninguna ronda.")
        }
        guard round.options.indices.contains(option) else { return .refused("Esa opción no existe.") }
        guard round.answers[guest] == nil else { return .refused("Ya habías respondido.") }
        round.answers[guest] = option
        remember(name: name, of: guest)
        if option == round.correct {
            let won = 500 + Int((500 * remaining / Self.quizSeconds).rounded())
            round.points[guest] = won
            scores[guest, default: 0] += won
        }
        quiz = round
        return .accepted
    }

    private mutating func remember(name: String, of guest: String) {
        let cleaned = Self.cleaned(name, limit: Self.nameLength)
        if !cleaned.isEmpty { names[guest] = cleaned }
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

        struct Glow: Encodable {
            /// Milliseconds since 1970 of a beat, and between beats.
            var beat: Double?
            var every: Double
            var drop: Double?
            var colours: [[Int]]
        }

        struct Round: Encodable {
            var options: [Option]
            /// Seconds left to answer; `nil` once the answer is on show.
            var left: Double?
            var picked: Int?
            var correct: Int?
            var points: Int?
            var scores: [Score]?
        }

        var title: String
        var now: String?
        var poll: [Option]?
        var battle: Bool
        var voted: Int?
        var requested: [Int]
        /// The cabin's clock in milliseconds since 1970, for the phones to set theirs by.
        var clock: Double
        var lights: Glow?
        var quiz: Round?
        var memory: Bool
        var sing: Words?

        struct Words: Encodable {
            var line: String
            var next: String?
            /// The cabin's clock, in milliseconds, at which `next` takes over.
            var at: Double?
        }
    }

    private struct MemoryReply: Encodable {
        var title: String
        var played: [String]
        var requested: [Score]
        var messages: [String]
        var scores: [Score]
        var photos: Int
        var chorus: Score?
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

    private static func milliseconds(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1_000).rounded()
    }

    private func quizReply(for guest: String, now: Date) -> StateReply.Round? {
        guard let quiz, let phase = quizPhase(now: now) else { return nil }
        let options = quiz.options.map { StateReply.Option(title: $0.title, artist: $0.artist, votes: 0) }
        switch phase {
        case .open(let remaining):
            return StateReply.Round(options: options, left: remaining, picked: quiz.answers[guest])
        case .reveal:
            return StateReply.Round(
                options: options, left: nil, picked: quiz.answers[guest], correct: quiz.correct,
                points: quiz.points[guest] ?? 0, scores: Array(scoreboard.prefix(Self.scoreboardSize))
            )
        }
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
            let quizRound = quizReply(for: guest, now: now)
            let glow = lights.map { lights in
                StateReply.Glow(
                    beat: lights.beatAt.map(Self.milliseconds), every: (lights.beatSeconds * 1_000).rounded(),
                    drop: lights.dropAt.map(Self.milliseconds), colours: lights.colours
                )
            }
            // While a round is open, saying what is playing would give the answer away.
            var playing = nowPlaying
            if let quizRound, quizRound.left != nil { playing = nil }
            return Self.json(StateReply(
                title: eventTitle, now: playing, poll: options, battle: poll?.isBattle ?? false,
                voted: poll == nil ? nil : votesByGuest[guest],
                requested: (requestsByGuest[guest] ?? []).sorted(),
                clock: Self.milliseconds(now), lights: glow, quiz: quizRound, memory: sharesMemory,
                sing: sing.map {
                    StateReply.Words(line: $0.line, next: $0.next, at: $0.nextAt.map(Self.milliseconds))
                }
            ))

        case ("GET", "/recuerdo"):
            guard sharesMemory else { return .text(404, "No existe.") }
            return HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: Data(MemoryPage.html.utf8))

        case ("GET", "/api/memory"):
            guard sharesMemory else { return .text(404, "No existe.") }
            return Self.json(MemoryReply(
                title: eventTitle, played: Array(memory.played.suffix(Self.memoryListSize)),
                requested: Array(mostRequested.prefix(10)),
                messages: Array(memory.messages.suffix(Self.memoryListSize)),
                scores: Array(scoreboard.prefix(10)), photos: memory.photoCount,
                chorus: memory.chorusPoints.map { Score(name: memory.chorusTitle ?? "", points: $0) }
            ))

        case ("POST", HTTPParser.photoPath):
            let guest = request.query["c"] ?? ""
            guard Self.isValid(guest: guest) else { return .text(400, "Petición no válida.") }
            return Self.reply(post(photo: request.body, name: request.query["name"] ?? "", guest: guest, now: now))

        case ("GET", "/api/search"):
            return Self.json(SearchReply(tracks: search(request.query["q"] ?? "")))

        case ("POST", "/api/request"), ("POST", "/api/vote"), ("POST", "/api/message"), ("POST", "/api/answer"):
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
            case "/api/answer":
                guard let option = sent.option else { return .text(400, "Petición no válida.") }
                return Self.reply(answer(option: option, name: sent.name ?? "", guest: sent.c, now: now))
            default:
                return Self.reply(post(message: sent.text ?? "", name: sent.name ?? "", guest: sent.c, now: now))
            }

        case (_, "/"), (_, "/api/state"), (_, "/api/search"), (_, "/api/request"), (_, "/api/vote"),
             (_, "/api/message"), (_, "/api/answer"), (_, "/api/photo"), (_, "/api/memory"), (_, "/recuerdo"):
            return .text(405, "Método no permitido.")

        default:
            return .text(404, "No existe.")
        }
    }
}
