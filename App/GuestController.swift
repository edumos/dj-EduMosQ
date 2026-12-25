import AudioEngine
import CoreImage.CIFilterBuiltins
import Foundation
import Guests
import MusicLibrary
import Network
import Observation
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

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private weak var stage: StageController?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connections: [ObjectIdentifier: GuestConnection] = [:]
    @ObservationIgnored private var timer: Timer?
    /// Which library track each number in the guests' catalogue stands for.
    @ObservationIgnored private var trackIDs: [UUID] = []
    @ObservationIgnored private var code: UIImage?
    @ObservationIgnored private var shownMessage: GuestBoard.Message?
    @ObservationIgnored private var shownSince = Date.distantPast

    private static let queue = DispatchQueue(label: "guests")
    private static let maximumConnections = 64

    /// Song requests and messages still waiting for the DJ.
    var pendingCount: Int {
        board.requests.count + board.pendingMessages.count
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
            problem = "El iPad no está en ninguna wifi. Conéctalo a la misma red que los invitados."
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
            problem = "No se pudo abrir la página para los invitados."
            return
        }

        started.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        started.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in
                    self?.stop()
                    self?.problem = "La página para los invitados dejó de funcionar. Vuelve a activarla."
                }
            }
        }
        started.start(queue: Self.queue)
        listener = started

        refreshCatalogue()
        let link = "http://\(host):\(usedPort)/"
        address = link
        code = Self.code(for: link)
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
        board.handle(request, now: Date())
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

        if shownMessage != nil, now.timeIntervalSince(shownSince) > GuestOverlay.messageSeconds {
            shownMessage = nil
        }
        var overlay = GuestOverlay(code: code, address: address)
        overlay.message = shownMessage
        overlay.messageStart = shownSince
        if let poll = board.poll {
            overlay.poll = zip(poll.options, poll.votes).map { (title: $0.title, votes: $1) }
        }
        stage.guests = overlay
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
        board.openPoll(options: choices)
        tick()
    }

    func closePoll() {
        lastWinner = board.closePoll().flatMap { track($0) }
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
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in self?.close() }
        read()
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, isComplete, error in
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
