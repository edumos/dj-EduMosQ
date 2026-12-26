import AudioEngine
import CoreImage.CIFilterBuiltins
import Foundation
import Guests
import MusicLibrary
import Network
import Observation
import SwiftUI
import UIKit

/// What the guests add to the big screen.
struct GuestOverlay {
    /// QR code of the page's address, while guests can join.
    var code: UIImage?
    var address: String?
    /// A message the DJ approved, and when it went up.
    var message: GuestBoard.Message?
    var messageStart = Date.distantPast
    /// The vote in progress: titles and votes.
    var poll: [(title: String, votes: Int)] = []
    var pollTitle = String(localized: "VOTA LA SIGUIENTE")
    /// What the code is for, written under it.
    var caption = String(localized: "PIDE TU CANCIÓN")
    /// A guest's photo the DJ just approved, and who sent it.
    var photo: UIImage?
    var photoName = ""
    var photoStart = Date.distantPast
    /// A round of "name that tune".
    var quiz: Quiz?
    /// While guests are guessing, the screen must not say what is playing.
    var hidesNowPlaying = false

    struct Quiz {
        var options: [String]
        /// When answering closes.
        var closes: Date
        /// The right option, once time is up.
        var correct: Int?
        var answers = 0
        var scores: [GuestBoard.Score] = []
    }

    static let photoSeconds = 10.0

    static let messageSeconds = 12.0
}

/// Lets guests take part from their phones: a small web server inside the
/// app, on the venue's wifi, serving one page. Off until the DJ turns it on.
@MainActor
@Observable
final class GuestController {
    private(set) var isRunning = false
    private(set) var address: String?
    private(set) var problem: String?
    /// The board as it is now, for the DJ's lists.
    private(set) var board = GuestBoard()
    /// The track that won the last vote.
    private(set) var lastWinner: Track?
    /// The phones glow with the music.
    private(set) var lightsOn = false
    /// The track that wins a vote goes to the free deck without being asked.
    var loadsWinner = UserDefaults.standard.bool(forKey: "pollLoadsWinner") {
        didSet { UserDefaults.standard.set(loadsWinner, forKey: "pollLoadsWinner") }
    }
    /// Why a game could not start.
    private(set) var gameProblem: String?
    /// Tracks played tonight, in order, "Title · Artist".
    private(set) var played: [String] = []
    /// The code on the screen leads to the night's summary instead of the party page.
    private(set) var showsMemoryCode = false

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private weak var stage: StageController?
    /// Where the night's loudest sing-along is kept.
    @ObservationIgnored weak var chorus: ChorusController?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connections: [ObjectIdentifier: GuestConnection] = [:]
    @ObservationIgnored private var timer: Timer?
    /// Which library track each number in the guests' catalogue stands for.
    @ObservationIgnored private var trackIDs: [UUID] = []
    @ObservationIgnored private var code: UIImage?
    @ObservationIgnored private var shownMessage: GuestBoard.Message?
    @ObservationIgnored private var shownSince = Date.distantPast
    @ObservationIgnored private var shownPhoto: UIImage?
    @ObservationIgnored private var shownPhotoName = ""
    @ObservationIgnored private var shownPhotoSince = Date.distantPast
    @ObservationIgnored private var shownMessages: [String] = []
    @ObservationIgnored private var memoryCode: UIImage?
    @ObservationIgnored private var link: String?

    private static let queue = DispatchQueue(label: "guests")
    private static let maximumConnections = 64

    /// Song requests and messages still waiting for the DJ.
    var pendingCount: Int {
        board.requests.count + board.pendingMessages.count + board.pendingPhotos.count
    }

    func attach(mixer: MixerEngine, library: LibraryModel, stage: StageController) {
        self.mixer = mixer
        self.library = library
        self.stage = stage
    }

    // MARK: - Server

    func start() {
        guard listener == nil else { return }
        guard let host = Self.localAddress() else {
            problem = String(localized: "El iPad no está en ninguna wifi. Conéctalo a la misma red que los invitados.")
            return
        }
        var started: NWListener?
        var usedPort: UInt16 = 0
        for port in UInt16(8080)...8090 {
            guard let endpoint = NWEndpoint.Port(rawValue: port),
                  let candidate = try? NWListener(using: .tcp, on: endpoint)
            else { continue }
            started = candidate
            usedPort = port
            break
        }
        guard let started else {
            problem = String(localized: "No se pudo abrir la página para los invitados.")
            return
        }

        started.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        started.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in
                    self?.stop()
                    self?.problem = String(localized: "La página para los invitados dejó de funcionar. Vuelve a activarla.")
                }
            }
        }
        started.start(queue: Self.queue)
        listener = started

        refreshCatalogue()
        let link = "http://\(host):\(usedPort)/"
        self.link = link
        address = link
        code = Self.code(for: link)
        memoryCode = Self.code(for: link + "recuerdo")
        problem = nil
        isRunning = true
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick()
    }

    func stop() {
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.close() }
        connections = [:]
        timer?.invalidate()
        timer = nil
        isRunning = false
        address = nil
        code = nil
        memoryCode = nil
        link = nil
        stage?.guests = GuestOverlay()
    }

    private func accept(_ connection: NWConnection) {
        guard isRunning, connections.count < Self.maximumConnections else {
            connection.cancel()
            return
        }
        let guest = GuestConnection(connection: connection, queue: Self.queue)
        let key = ObjectIdentifier(guest)
        connections[key] = guest
        guest.onRequest = { [weak self] request in
            // Answered on the main actor, where the board lives.
            await MainActor.run { self?.answer(request) ?? HTTPResponse.text(404, "No existe.") }
        }
        guest.onClose = { [weak self] in
            Task { @MainActor in self?.connections[key] = nil }
        }
        guest.start()
    }

    private func answer(_ request: HTTPRequest) -> HTTPResponse {
        // The photos of the night's summary are files of the app, not the board's.
        if request.method == "GET", request.path.hasPrefix("/photo/") {
            guard board.sharesMemory, let stage, let index = Int(request.path.dropFirst("/photo/".count)),
                  stage.photoURLs.indices.contains(index),
                  let data = try? Data(contentsOf: stage.photoURLs[index])
            else { return .text(404, "No existe.") }
            return HTTPResponse(status: 200, contentType: "image/jpeg", body: data)
        }
        return board.handle(request, now: Date())
    }

    // MARK: - Keeping the page and the screen up to date

    /// The library as guests can search it: titles and artists only.
    func refreshCatalogue() {
        guard let library else { return }
        let tracks = library.library.search("", sort: .title)
        trackIDs = tracks.map(\.id)
        board.setCatalogue(tracks.enumerated().map { index, track in
            GuestTrack(id: index, title: track.title, artist: track.artist ?? "")
        })
    }

    private func tick() {
        guard let stage else { return }
        let now = Date()
        let frame = stage.frame(at: now)
        let playing = frame.title.map { title in frame.artist.map { "\(title) · \($0)" } ?? title }
        if board.nowPlaying != playing { board.nowPlaying = playing }
        if board.eventTitle != stage.settings.title { board.eventTitle = stage.settings.title }

        // The night's history: every track that got to lead the mix.
        if frame.isPlaying, let playing, !played.suffix(3).contains(playing), played.count < 500 {
            played.append(playing)
        }
        var memory = GuestBoard.Memory()
        memory.played = played
        memory.messages = shownMessages
        memory.photoCount = stage.photoURLs.count

        memory.chorusPoints = chorus?.record?.score
        memory.chorusTitle = chorus?.record?.title
        if board.memory != memory { board.memory = memory }

        // While the room sings, the words go to the phones too.
        var sing: GuestBoard.Sing?
        if frame.chorus != nil || stage.karaokeDeck != nil, let lyric = frame.lyric {
            sing = GuestBoard.Sing(line: lyric.current, next: lyric.next, nextAt: now.addingTimeInterval(lyric.remaining))
        }
        let moved = abs((sing?.nextAt ?? now).timeIntervalSince(board.sing?.nextAt ?? now)) > 0.3
        if board.sing?.line != sing?.line || board.sing?.next != sing?.next || moved { board.sing = sing }

        let lights = lightsOn ? Self.lights(for: frame, now: now) : nil
        if board.lights != lights { board.lights = lights }
        // A finished round goes away by itself.
        if board.quiz != nil, board.quizPhase(now: now) == nil { board.endQuiz() }

        if shownMessage != nil, now.timeIntervalSince(shownSince) > GuestOverlay.messageSeconds {
            shownMessage = nil
        }
        if shownPhoto != nil, now.timeIntervalSince(shownPhotoSince) > GuestOverlay.photoSeconds {
            shownPhoto = nil
        }
        var overlay = GuestOverlay(code: showsMemoryCode ? memoryCode : code, address: address)
        if showsMemoryCode { overlay.caption = String(localized: "LLÉVATE EL RECUERDO") }
        overlay.message = shownMessage
        overlay.messageStart = shownSince
        overlay.photo = shownPhoto
        overlay.photoName = shownPhotoName
        overlay.photoStart = shownPhotoSince
        if let poll = board.poll {
            overlay.poll = zip(poll.options, poll.votes).map { (title: $0.title, votes: $1) }
            if poll.isBattle { overlay.pollTitle = String(localized: "¿QUIÉN GANA?") }
        }
        if let quiz = board.quiz, let phase = board.quizPhase(now: now) {
            var shown = GuestOverlay.Quiz(
                options: quiz.options.map(\.title),
                closes: quiz.start.addingTimeInterval(GuestBoard.quizSeconds)
            )
            shown.answers = quiz.answers.count
            if phase == .reveal {
                shown.correct = quiz.correct
                shown.scores = Array(board.scoreboard.prefix(GuestBoard.scoreboardSize))
            } else {
                overlay.hidesNowPlaying = true
            }
            overlay.quiz = shown
        }
        stage.guests = overlay
    }

    /// What the phones need to glow in time with the deck that leads.
    private static func lights(for frame: StageFrame, now: Date) -> GuestBoard.Lights {
        var lights = GuestBoard.Lights(colours: [rgb(frame.tint), rgb(frame.otherTint)])
        guard frame.isPlaying, frame.moment.hasBeat, frame.beatSeconds > 0 else { return lights }
        lights.beatSeconds = frame.beatSeconds
        lights.beatAt = now.addingTimeInterval(-frame.moment.beatPhase * frame.beatSeconds)
        if let ahead = frame.moment.beatsToDrop, ahead * frame.beatSeconds < 60 {
            lights.dropAt = now.addingTimeInterval(ahead * frame.beatSeconds)
        } else if let since = frame.moment.beatsSinceDrop, since * frame.beatSeconds < 4 {
            // Keep saying it for a moment, so every phone gets to burst.
            lights.dropAt = now.addingTimeInterval(-since * frame.beatSeconds)
        }
        return lights
    }

    private static func rgb(_ colour: Color) -> [Int] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(colour).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
    }

    private func track(_ guestTrack: GuestTrack) -> Track? {
        guard trackIDs.indices.contains(guestTrack.id) else { return nil }
        return library?.library.track(trackIDs[guestTrack.id])
    }

    // MARK: - The DJ's actions

    /// Puts a requested track on the deck that is free.
    func load(_ request: GuestBoard.Request) {
        guard let track = track(request.track) else { return }
        load(track)
        board.clearRequest(request.id)
    }

    func dismiss(_ request: GuestBoard.Request) {
        board.clearRequest(request.id)
    }

    /// The winner that was loaded by itself, to tell the DJ which it was.
    private(set) var announcedWinner: String?

    func loadWinner() {
        guard let lastWinner else { return }
        load(lastWinner)
        self.lastWinner = nil
    }

    private func load(_ track: Track) {
        guard let mixer, let library else { return }
        let deck = mixer.decks.first(where: { !$0.isPlaying }) ?? mixer.decks[1]
        Task { await library.load(track, into: deck) }
    }

    /// Shows a guest's message on the big screen.
    func approve(_ message: GuestBoard.Message) {
        guard let taken = board.takeMessage(message.id) else { return }
        shownMessage = taken
        shownSince = Date()
        shownMessages.append(taken.name.isEmpty ? taken.text : "\(taken.text) — \(taken.name)")
        tick()
    }

    /// Puts a guest's photo on the big screen for a moment, and on the photo wall.
    func approve(_ photo: GuestBoard.Photo) {
        guard let taken = board.takePhoto(photo.id), let stage else { return }
        Task {
            guard let saved = await stage.addPhoto(taken.data) else { return }
            shownPhoto = saved
            shownPhotoName = taken.name
            shownPhotoSince = Date()
            tick()
        }
    }

    func reject(_ photo: GuestBoard.Photo) {
        board.takePhoto(photo.id)
    }

    // MARK: - Lights, games and the night's summary

    func setLights(_ on: Bool) {
        lightsOn = on
        tick()
    }

    /// Starts a round of "name that tune" about the track that is playing.
    func startQuiz() {
        guard let stage else { return }
        refreshCatalogue()
        let frame = stage.frame(at: Date())
        guard frame.isPlaying, let title = frame.title else {
            gameProblem = String(localized: "Pon a sonar una pista antes de empezar la ronda.")
            return
        }
        // Three other titles from the library to choose among.
        var seen: Set<String> = [title.lowercased()]
        var decoys: [GuestTrack] = []
        for candidate in board.catalogue.shuffled() where decoys.count < 3 {
            guard seen.insert(candidate.title.lowercased()).inserted else { continue }
            decoys.append(candidate)
        }
        guard decoys.count == 3 else {
            gameProblem = String(localized: "Hacen falta al menos cuatro pistas distintas en la biblioteca.")
            return
        }
        var options = decoys
        let correct = Int.random(in: 0...3)
        options.insert(GuestTrack(id: -1, title: title, artist: frame.artist ?? ""), at: correct)
        gameProblem = nil
        board.startQuiz(options: options, correct: correct, now: Date())
        tick()
    }

    func endQuiz() {
        board.endQuiz()
        tick()
    }

    func resetScores() {
        board.resetScores()
    }

    /// Opens a vote between two sides, e.g. the teams of a dance battle.
    func openBattle(_ first: String, _ second: String) {
        let sides = [first, second].map { $0.trimmingCharacters(in: .whitespaces) }
        guard sides.allSatisfy({ !$0.isEmpty }), sides[0] != sides[1] else {
            gameProblem = String(localized: "Escribe dos nombres distintos para la batalla.")
            return
        }
        gameProblem = nil
        lastWinner = nil
        board.openBattle(sides: sides)
        tick()
    }

    func setSharesMemory(_ on: Bool) {
        board.sharesMemory = on
        if !on { showsMemoryCode = false }
        tick()
    }

    func setShowsMemoryCode(_ on: Bool) {
        showsMemoryCode = on && board.sharesMemory
        tick()
    }

    func reject(_ message: GuestBoard.Message) {
        board.takeMessage(message.id)
    }

    /// Opens a vote between three tracks that mix well with what is playing,
    /// so whichever wins, the next mix works.
    func openPoll() {
        guard let mixer, let library else { return }
        refreshCatalogue()
        let onDecks = Set(library.deckTrackIDs.values)
        var options: [UUID] = []
        if let playing = mixer.decks.first(where: { $0.isPlaying && $0.hasTrack }), let bpm = playing.bpm {
            options = library.library
                .suggestions(bpm: bpm, key: playing.analysis?.key, excluding: onDecks, limit: 3)
                .map(\.track.id)
        }
        // Not enough that fit: fill up with anything else.
        for id in trackIDs.shuffled() where options.count < 3 && !options.contains(id) && !onDecks.contains(id) {
            options.append(id)
        }
        let choices = options.compactMap { id in
            trackIDs.firstIndex(of: id).flatMap { index in board.catalogue.first { $0.id == index } }
        }
        lastWinner = nil
        announcedWinner = nil
        board.openPoll(options: choices)
        tick()
    }

    func closePoll() {
        if let poll = board.poll, poll.isBattle {
            // A battle ends with the result on the big screen.
            let most = poll.votes.max() ?? 0
            let leaders = poll.options.indices.filter { poll.votes[$0] == most }
            let text = leaders.count == 1 ? String(localized: "¡Gana \(poll.options[leaders[0]].title)!") : String(localized: "¡Empate!")
            shownMessage = GuestBoard.Message(id: 0, name: "", text: text)
            shownSince = Date()
            board.closePoll()
            lastWinner = nil
        } else {
            lastWinner = board.closePoll().flatMap { track($0) }
            if loadsWinner, let winner = lastWinner {
                announcedWinner = winner.title
                loadWinner()
            }
        }
        tick()
    }

    // MARK: - Address and code

    /// The iPad's address on the wifi, as text.
    private static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: [String: String] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  (entry.pointee.ifa_flags & UInt32(IFF_UP)) != 0,
                  (entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK)) == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST
            )
            if result == 0 { found[String(cString: entry.pointee.ifa_name)] = String(cString: host) }
        }
        // Wifi first; then the network the iPad itself shares as a hotspot.
        return found["en0"] ?? found.first(where: { $0.key.hasPrefix("bridge") })?.value
            ?? found.first(where: { $0.key.hasPrefix("en") })?.value
    }

    private static func code(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let image = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

/// One guest's connection: reads a request, sends the answer and hangs up.
/// Lives on the server's queue.
private final class GuestConnection: @unchecked Sendable {
    var onRequest: (@Sendable (HTTPRequest) async -> HTTPResponse)?
    var onClose: (@Sendable () -> Void)?

    private let connection: NWConnection
    private let queue: DispatchQueue
    private var received = Data()
    private var isClosed = false

    init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    func start() {
        connection.start(queue: queue)
        // Nobody gets to hold a connection open.
        queue.asyncAfter(deadline: .now() + 20) { [weak self] in self?.close() }
        read()
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data { self.received.append(data) }
            switch HTTPParser.parse(self.received) {
            case .request(let request):
                let handler = self.onRequest
                Task {
                    let response = await handler?(request) ?? HTTPResponse.text(404, "No existe.")
                    self.queue.async { self.send(response) }
                }
            case .invalid(let status):
                self.send(HTTPResponse.text(status, "Petición no válida."))
            case .incomplete:
                if isComplete || error != nil {
                    self.close()
                } else {
                    self.read()
                }
            }
        }
    }

    private func send(_ response: HTTPResponse) {
        guard !isClosed else { return }
        connection.send(content: response.serialized(), completion: .contentProcessed { [weak self] _ in
            self?.queue.async { self?.close() }
        })
    }

    func close() {
        queue.async { [self] in
            guard !isClosed else { return }
            isClosed = true
            connection.cancel()
            onClose?()
        }
    }
}
