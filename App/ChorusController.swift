import Analysis
import AudioEngine
import AVFAudio
import Foundation
import Observation

/// "El coro es tuyo": pulls the music back for a few beats so the crowd can
/// be heard singing, alone or as a duel between two sides, and measures how
/// loud they were.
@MainActor
@Observable
final class ChorusController {
    /// A sing-along is running, from the warning to the last cut.
    private(set) var isActive = false
    /// The microphone is open to measure the crowd.
    private(set) var measuresCrowd = false
    private(set) var isOpeningMicrophone = false
    private(set) var problem: String?
    /// The loudest sing-along of the night and the track it was on.
    private(set) var record: Record?

    struct Record: Equatable {
        var score: Int
        var title: String
    }

    /// Cuts of four bars instead of two.
    var longCuts = UserDefaults.standard.bool(forKey: "chorusLongCuts") {
        didSet { UserDefaults.standard.set(longCuts, forKey: "chorusLongCuts") }
    }

    /// How far the filter closes during a cut: about 250 Hz, which leaves the
    /// kick and the bass and takes the voice out.
    private static let cutFilter: Float = -0.8
    private static let resultSeconds = 9.0

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var stage: StageController?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private let meter = CrowdMeter()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var identity = ""
    @ObservationIgnored private var isCut = false
    @ObservationIgnored private var savedFilter: Float = 0
    @ObservationIgnored private var savedMelody: Float = 1
    @ObservationIgnored private var levelSum = 0.0
    @ObservationIgnored private var levelCount = 0
    @ObservationIgnored private var lyricTracks: [Int: UUID] = [:]

    func attach(mixer: MixerEngine, stage: StageController, library: LibraryModel) {
        self.mixer = mixer
        self.stage = stage
        self.library = library
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private static func identity(of deck: Deck) -> String {
        "\(deck.title ?? "")#\(deck.duration)"
    }

    // MARK: - Starting and stopping

    /// Starts a sing-along on the deck the audience hears. With `duel`, two
    /// sides sing one after the other and the louder one wins.
    func start(duel: Bool) {
        guard !isActive, let stage, let deck = stage.leadDeck() else {
            if !isActive { problem = String(localized: "Pon a sonar una pista antes de lanzar el coro.") }
            return
        }
        var show = StageController.ChorusShow(
            plan: SingAlong(startBeat: 8, cutBeats: longCuts ? 16 : 8, gapBeats: 8, turns: duel ? 2 : 1),
            deck: deck.index
        )
        if let beat = stage.beat(of: deck) {
            show.plan.startBeat = SingAlong.start(after: beat)
        } else {
            // No beat grid: count half seconds from now instead.
            show.clockStart = Date()
        }
        if duel {
            let defaults = UserDefaults.standard
            show.sides = [
                defaults.string(forKey: "battleFirst") ?? String(localized: "Equipo A"),
                defaults.string(forKey: "battleSecond") ?? String(localized: "Equipo B"),
            ]
        }
        show.measures = measuresCrowd
        identity = Self.identity(of: deck)
        isCut = false
        problem = nil
        stage.chorusResult = nil
        stage.chorus = show
        isActive = true
    }

    /// Stops at once and gives the music back.
    func cancel() {
        if isCut, let mixer, let show = stage?.chorus, mixer.decks.indices.contains(show.deck) {
            restore(mixer.decks[show.deck])
        }
        isCut = false
        stage?.chorus = nil
        isActive = false
    }

    private func applyCut(to deck: Deck) {
        savedFilter = deck.filterKnob
        savedMelody = deck.melodyLevel
        deck.setFilterKnob(Self.cutFilter)
        // With the track split in parts, the drums stay and the rest goes.
        if deck.hasStems { deck.setMelodyLevel(0) }
        levelSum = 0
        levelCount = 0
        isCut = true
    }

    private func restore(_ deck: Deck) {
        deck.setFilterKnob(savedFilter)
        if deck.hasStems { deck.setMelodyLevel(savedMelody) }
        isCut = false
    }

    // MARK: - The microphone

    /// Opens or closes the microphone that measures the crowd. Opening it
    /// restarts the audio for an instant, so it is best done before the party.
    func setMeasuresCrowd(_ on: Bool) async {
        guard let mixer, !isOpeningMicrophone else { return }
        guard on else {
            meter.stop()
            mixer.setMeasuring(false)
            measuresCrowd = false
            return
        }
        isOpeningMicrophone = true
        defer { isOpeningMicrophone = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = String(localized: "Sin permiso para usar el micrófono. Actívalo en Ajustes → EduMosQ.")
            return
        }
        mixer.setMeasuring(true)
        // Let the audio route settle after opening the microphone.
        try? await Task.sleep(for: .milliseconds(500))
        do {
            try meter.start()
            measuresCrowd = true
            problem = nil
        } catch {
            mixer.setMeasuring(false)
            problem = String(localized: "No se pudo abrir el micrófono para medir a la sala.")
        }
    }

    // MARK: - Every twentieth of a second

    private func tick() {
        guard let mixer, let stage else { return }
        ticks += 1
        let now = Date()
        refreshLyrics(mixer: mixer, stage: stage)

        if measuresCrowd {
            if !mixer.isMeasuring {
                // Something else closed the microphone (a room measurement).
                meter.stop()
                measuresCrowd = false
            } else if !meter.isRunning, ticks % 40 == 0 {
                try? meter.start()
            }
        }
        if let result = stage.chorusResult, now.timeIntervalSince(result.start) > Self.resultSeconds {
            stage.chorusResult = nil
        }

        guard isActive, var show = stage.chorus, mixer.decks.indices.contains(show.deck) else { return }
        let deck = mixer.decks[show.deck]
        guard deck.isPlaying, deck.hasTrack, Self.identity(of: deck) == identity else {
            cancel()
            return
        }
        let beat: Double
        if let start = show.clockStart {
            beat = now.timeIntervalSince(start) / 0.5
        } else if let current = stage.beat(of: deck), current > show.plan.startBeat - 64 {
            beat = current
        } else {
            // The track was moved far back, or lost its grid.
            cancel()
            return
        }

        let phase = show.plan.phase(at: beat)
        if case .singing = phase {
            if !isCut { applyCut(to: deck) }
            if measuresCrowd {
                levelSum += meter.level
                levelCount += 1
            }
        } else if isCut {
            restore(deck)
            show.scores.append(levelCount > 0 ? Int((100 * levelSum / Double(levelCount)).rounded()) : 0)
        }
        show.measures = measuresCrowd
        show.level = measuresCrowd ? meter.level : 0

        if phase == .finished {
            finish(show, title: deck.title ?? "", now: now)
        } else {
            stage.chorus = show
        }
    }

    private func finish(_ show: StageController.ChorusShow, title: String, now: Date) {
        var result = StageController.ChorusResult(title: String(localized: "¡ASÍ SE CANTA!"), start: now)
        if show.measures, !show.scores.isEmpty {
            let best = show.scores.max() ?? 0
            let isRecord = best > 0 && best > (record?.score ?? 0)
            if isRecord { record = Record(score: best, title: title) }
            if show.sides.count == 2, show.scores.count == 2 {
                let difference = show.scores[0] - show.scores[1]
                result.title = abs(difference) <= 1 ? String(localized: "¡EMPATE!") : String(localized: "¡GANA \(show.sides[difference > 0 ? 0 : 1].uppercased())!")
                result.scores = zip(show.sides, show.scores).map { StageController.ChorusScore(name: $0, points: $1) }
            } else {
                result.title = isRecord ? String(localized: "¡RÉCORD DE LA NOCHE!") : String(localized: "¡QUÉ CORO!")
                result.scores = [StageController.ChorusScore(name: "", points: best)]
            }
            result.isRecord = isRecord
        }
        stage?.chorus = nil
        stage?.chorusResult = result
        isActive = false
    }

    /// Looks for an .lrc file whenever a deck gets another track.
    private func refreshLyrics(mixer: MixerEngine, stage: StageController) {
        guard let library, ticks % 10 == 0 else { return }
        for deck in mixer.decks {
            let id = library.deckTrackIDs[deck.index]
            guard lyricTracks[deck.index] != id else { continue }
            lyricTracks[deck.index] = id
            stage.lyricsByDeck[deck.index] = library.lyrics(onDeck: deck.index)
        }
    }
}
