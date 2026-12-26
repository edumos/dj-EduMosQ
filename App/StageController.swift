import Analysis
import AudioEngine
import Foundation
import MusicLibrary
import Observation
import SwiftUI
import UIKit

/// Everything the show on the big screen needs at one instant, as plain values.
struct StageFrame {
    var moment = StageMoment()
    var isPlaying = false
    /// Colour of the deck the audience hears most, and of the other one.
    var tint = Neon.cyan
    var otherTint = Neon.magenta
    /// Level of the sound around the playhead, 0…1 each.
    var rays: [Double] = []
    /// Level of the master right now, 0…1.
    var level = 0.0
    var title: String?
    var artist: String?
    var nextTitle: String?
    /// Seconds between beats as they sound now; 0 without a beat grid.
    var beatSeconds = 0.0
    /// Where the sing-along is, if one is running.
    var chorus: SingAlong.Phase?
    /// The words being sung, when the track has them and they should show.
    var lyric: Lyrics.Moment?
    var date = Date()
}

/// Runs the show for a television or projector: which scene is on, the
/// event's texts, the photos, and the special moments of the night.
@MainActor
@Observable
final class StageController {
    enum Template: String, CaseIterable, Codable, Identifiable {
        case party, birthday, newYear, graduation, wedding

        var id: String { rawValue }

        var label: String {
            switch self {
            case .party: String(localized: "Fiesta")
            case .birthday: String(localized: "Cumpleaños")
            case .newYear: String(localized: "Fin de año")
            case .graduation: String(localized: "Graduación")
            case .wedding: String(localized: "Boda")
            }
        }

        /// What goes on screen until the user writes something else.
        var defaultTitle: String {
            switch self {
            case .party: String(localized: "¡Que empiece la fiesta!")
            case .birthday: String(localized: "¡Feliz cumpleaños!")
            case .newYear: String(localized: "¡Feliz año nuevo!")
            case .graduation: String(localized: "¡Felicidades, graduados!")
            case .wedding: String(localized: "¡Vivan los novios!")
            }
        }
    }

    enum Scene: String, CaseIterable, Codable, Identifiable {
        case visuals, photos, camera

        var id: String { rawValue }

        var label: String {
            switch self {
            case .visuals: String(localized: "Visuales")
            case .photos: String(localized: "Fotos")
            case .camera: String(localized: "Cámara")
            }
        }
    }

    enum Moment: String, Equatable {
        case cake, toast, countdown, midnight

        /// Seconds it stays on screen.
        var duration: TimeInterval {
            switch self {
            case .cake: 14
            case .toast: 10
            case .countdown: 16
            case .midnight: 30
            }
        }
    }

    struct Settings: Codable, Equatable {
        var template = Template.party
        var title = Template.party.defaultTitle
        /// Who the party is for: "Ana", "Ana y Luis", "Promoción 2026".
        var names = ""
        var scene = Scene.visuals
        var showsTitle = true
        var showsNowPlaying = true
        var showsDropCountdown = true
        var showsConfetti = true
        var playsSoundOnMoments = true
        var usesFrontCamera = false
        /// Fin de año: count down to midnight on screen.
        var countsToMidnight = true
        /// Fin de año: at midnight, start the deck that is waiting.
        var playsAtMidnight = false
    }

    var settings = Settings() {
        didSet {
            guard settings != oldValue else { return }
            if let data = try? JSONEncoder().encode(settings) {
                UserDefaults.standard.set(data, forKey: Self.settingsKey)
            }
        }
    }

    /// Seconds the picture takes to reach the audience's eyes, e.g. over
    /// AirPlay. The external screen is drawn this far ahead of the music.
    var screenDelay = UserDefaults.standard.double(forKey: StageController.delayKey) {
        didSet { UserDefaults.standard.set(screenDelay, forKey: Self.delayKey) }
    }

    static let maximumScreenDelay = 3.0
    private static let delayKey = "stageScreenDelay"

    /// A sing-along in progress: the plan and what has been measured so far.
    struct ChorusShow {
        var plan: SingAlong
        /// The deck whose music is pulled back.
        var deck: Int
        /// Set when the track has no beat grid: the plan counts half seconds from here.
        var clockStart: Date?
        /// The two sides of a duel; empty when everyone sings together.
        var sides: [String] = []
        /// The microphone is measuring the crowd.
        var measures = false
        /// How loud the crowd is right now, 0…1.
        var level = 0.0
        /// One per finished turn, 0…100.
        var scores: [Int] = []
    }

    struct ChorusScore {
        var name: String
        var points: Int
    }

    struct ChorusResult {
        var title: String
        var scores: [ChorusScore] = []
        var isRecord = false
        var start: Date
    }

    /// Set by `ChorusController`.
    var chorus: ChorusShow?
    var chorusResult: ChorusResult?
    /// The words of the track on each deck, when there is an .lrc file for it.
    /// The deck whose song the room is singing as karaoke, without its singer.
    var karaokeDeck: Int?
    @ObservationIgnored var lyricsByDeck: [Int: Lyrics] = [:]
    /// Show the words all the time, not only during a sing-along.
    var showsLyrics = UserDefaults.standard.bool(forKey: "stageShowsLyrics") {
        didSet { UserDefaults.standard.set(showsLyrics, forKey: "stageShowsLyrics") }
    }

    /// The music videos of the decks, for the screens that show the stage.
    let video = VideoController()

    /// A television or projector is showing the stage.
    private(set) var isExternalConnected = false
    private(set) var photoURLs: [URL] = []
    private(set) var activeMoment: Moment?
    private(set) var momentStart = Date.distantPast
    /// The next midnight that starts a year.
    private(set) var midnight = StageController.nextNewYear(after: Date())
    private(set) var photoError: String?
    /// What the guests add to the screen: the code to join, their messages
    /// and the vote. Set by `GuestController`.
    var guests = GuestOverlay()
    /// The camera for the dance-floor scene.
    @ObservationIgnored let camera = CameraFeed()

    static let countdownSeconds = 10.0
    static let maximumPhotos = 60
    /// With the ones guests send during the night.
    static let maximumPhotosWithGuests = 200
    private static let settingsKey = "stageSettings"

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private weak var automix: AutomixController?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var structures: [Int: (identity: String, structure: TrackStructure?)] = [:]
    @ObservationIgnored private var midnightFired = false
    @ObservationIgnored private var countdownSounded = false

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = saved
        }
        photoURLs = Self.savedPhotos()
    }

    func attach(mixer: MixerEngine, library: LibraryModel, automix: AutomixController) {
        self.mixer = mixer
        self.library = library
        self.automix = automix
        video.attach(mixer: mixer, library: library)
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func setExternalConnected(_ connected: Bool) {
        isExternalConnected = connected
    }

    /// Switches template, replacing the title if the user had not changed it.
    func setTemplate(_ template: Template) {
        let untouched = settings.title.isEmpty || settings.title == settings.template.defaultTitle
        settings.template = template
        if untouched { settings.title = template.defaultTitle }
    }

    // MARK: - Moments

    func trigger(_ moment: Moment) {
        activeMoment = moment
        momentStart = Date()
        countdownSounded = false
        // The countdown makes its noise when it reaches zero.
        if moment != .countdown { playMomentSound() }
    }

    func endMoment() {
        activeMoment = nil
    }

    private func playMomentSound() {
        guard settings.playsSoundOnMoments, let mixer, mixer.isRunning else { return }
        // The air horn among the built-in sampler sounds.
        mixer.sampler.trigger(4)
    }

    private func tick() {
        let now = Date()
        if let moment = activeMoment {
            let elapsed = now.timeIntervalSince(momentStart)
            if moment == .countdown, !countdownSounded, elapsed >= Self.countdownSeconds {
                countdownSounded = true
                playMomentSound()
            }
            if elapsed >= moment.duration { activeMoment = nil }
        }

        guard settings.template == .newYear, settings.countsToMidnight else { return }
        if !midnightFired, now >= midnight {
            midnightFired = true
            trigger(.midnight)
            if settings.playsAtMidnight { startWaitingDeck() }
        } else if midnightFired, now.timeIntervalSince(midnight) > 3_600 {
            // Ready for next year, for the app that is never closed.
            midnight = Self.nextNewYear(after: now)
            midnightFired = false
        }
    }

    /// Cuts to the deck that has a track loaded and is not playing.
    private func startWaitingDeck() {
        guard let mixer, let deck = mixer.decks.first(where: { $0.hasTrack && !$0.isPlaying }) else { return }
        deck.togglePlay()
        mixer.setCrossfader(deck.index == 0 ? -1 : 1)
    }

    nonisolated static func nextNewYear(after date: Date) -> Date {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date) + 1
        return calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? date.addingTimeInterval(86_400)
    }

    /// The year that starts at `midnight`, for the greeting.
    var newYear: Int {
        Calendar.current.component(.year, from: midnight)
    }

    // MARK: - Photos

    private static var photoFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Escena", isDirectory: true)
    }

    private static func savedPhotos() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: photoFolder, includingPropertiesForKeys: nil
        )) ?? []
        return files.filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Replaces the photo wall with these pictures, given as encoded image
    /// data. They are scaled down and kept inside the app.
    func setPhotos(_ pictures: [Data]) async {
        let folder = Self.photoFolder
        let limit = Self.maximumPhotos
        let failed = await Task.detached(priority: .userInitiated) { () -> Int in
            let files = FileManager.default
            try? files.removeItem(at: folder)
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            var failures = 0
            for (index, data) in pictures.prefix(limit).enumerated() {
                guard let image = UIImage(data: data), let scaled = StageController.scaled(image, longestSide: 1_600),
                      let encoded = scaled.jpegData(compressionQuality: 0.82)
                else {
                    failures += 1
                    continue
                }
                let url = folder.appendingPathComponent(String(format: "%03d.jpg", index))
                if (try? encoded.write(to: url, options: .atomic)) == nil { failures += 1 }
            }
            return failures
        }.value
        photoURLs = Self.savedPhotos()
        photoError = failed > 0 ? String(localized: "No se pudieron usar \(failed) foto(s).") : nil
    }

    /// Adds one picture to the end of the photo wall, e.g. one a guest sent.
    /// The data comes from a stranger's phone: it is decoded and drawn again
    /// here, so only the pixels are kept. Returns the picture as saved.
    func addPhoto(_ data: Data) async -> UIImage? {
        guard photoURLs.count < Self.maximumPhotosWithGuests else {
            photoError = String(localized: "El muro de fotos está lleno.")
            return nil
        }
        let folder = Self.photoFolder
        let last = photoURLs.compactMap { Int($0.deletingPathExtension().lastPathComponent) }.max() ?? -1
        let url = folder.appendingPathComponent(String(format: "%03d.jpg", last + 1))
        let saved = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let image = UIImage(data: data), let scaled = StageController.scaled(image, longestSide: 1_600),
                  let encoded = scaled.jpegData(compressionQuality: 0.82),
                  (try? encoded.write(to: url, options: .atomic)) != nil
            else { return nil }
            return scaled
        }.value
        photoURLs = Self.savedPhotos()
        if saved == nil { photoError = String(localized: "Esa foto no se pudo usar.") }
        return saved
    }

    func removePhotos() {
        try? FileManager.default.removeItem(at: Self.photoFolder)
        photoURLs = []
        photoError = nil
    }

    private nonisolated static func scaled(_ image: UIImage, longestSide: CGFloat) -> UIImage? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let factor = min(longestSide / longest, 1)
        let size = CGSize(width: (image.size.width * factor).rounded(), height: (image.size.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: - The instant

    /// What the show should draw right now. Reads the decks live, so call it
    /// once per frame, on the main actor.
    /// `ahead` is how many seconds into the future to look, for a screen that
    /// shows the picture late; `date` should already include it.
    func frame(at date: Date, ahead: TimeInterval = 0) -> StageFrame {
        var frame = StageFrame()
        frame.date = date
        guard let mixer, mixer.decks.count == 2 else { return frame }
        frame.level = Double(min(max(mixer.peakLeft, mixer.peakRight), 1))

        guard let lead = leadDeck() else {
            // Nothing playing: show what is loaded, if anything.
            if let waiting = mixer.decks.first(where: \.hasTrack) { frame.nextTitle = waiting.title }
            return frame
        }
        let other = mixer.decks[1 - lead.index]
        frame.isPlaying = true
        frame.tint = lead.index == 0 ? DeckTint.a : DeckTint.b
        frame.otherTint = lead.index == 0 ? DeckTint.b : DeckTint.a
        frame.title = lead.title
        frame.artist = lead.artist
        frame.nextTitle = other.hasTrack && !other.isPlaying ? other.title : automix?.upNext?.title

        // The track moves faster or slower than the clock with the tempo fader.
        let position = lead.livePosition() + ahead * Double(lead.tempoRatio)
        let shape = structure(of: lead)
        frame.moment = StageMoment.at(position: position, structure: shape)
        if let shape, lead.tempoRatio > 0 {
            frame.beatSeconds = shape.beatInterval / Double(lead.tempoRatio)
        }

        if let chorus {
            if let start = chorus.clockStart {
                frame.chorus = chorus.plan.phase(at: date.timeIntervalSince(start) / 0.5)
            } else if chorus.deck == lead.index, frame.moment.hasBeat {
                frame.chorus = chorus.plan.phase(at: frame.moment.beat)
            }
        }
        if showsLyrics || frame.chorus != nil, let lyrics = lyricsByDeck[lead.index] {
            frame.lyric = lyrics.moment(at: position)
        }

        if let waveform = lead.waveform, waveform.columnCount > 0 {
            let count = 96
            var rays = [Double](repeating: 0, count: count)
            let column = Int(position * waveform.columnsPerSecond)
            for index in 0..<count {
                let at = column + (index - count / 2) * 2
                guard at >= 0, at < waveform.columnCount else { continue }
                rays[index] = (0.5 * Double(waveform.low[at]) + 0.3 * Double(waveform.mid[at])
                    + 0.2 * Double(waveform.high[at])) / 255
            }
            frame.rays = rays
        }
        return frame
    }

    /// The deck the audience hears most: with both playing, the one the
    /// crossfader favours.
    func leadDeck() -> Deck? {
        guard let mixer, mixer.decks.count == 2 else { return nil }
        let playing = mixer.decks.filter { $0.isPlaying && $0.hasTrack }
        return playing.count == 2 ? mixer.decks[mixer.crossfader <= 0 ? 0 : 1] : playing.first
    }

    /// Where `deck` is on its phrase grid, in beats; `nil` without a beat grid.
    func beat(of deck: Deck) -> Double? {
        let moment = StageMoment.at(position: deck.livePosition(), structure: structure(of: deck))
        return moment.hasBeat ? moment.beat : nil
    }

    /// The deck's structure, worked out once per track.
    private func structure(of deck: Deck) -> TrackStructure? {
        let identity = "\(deck.title ?? "")#\(deck.duration)#\(deck.analysis?.bpm ?? 0)#\(deck.waveform?.columnCount ?? 0)"
        if let cached = structures[deck.index], cached.identity == identity { return cached.structure }
        var structure: TrackStructure?
        if let waveform = deck.waveform, let analysis = deck.analysis {
            structure = TrackStructure.analyse(waveform: waveform, analysis: analysis, duration: deck.duration)
        }
        structures[deck.index] = (identity: identity, structure: structure)
        return structure
    }
}
