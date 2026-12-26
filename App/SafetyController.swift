import AudioEngine
import Foundation
import MusicLibrary
import Observation
import UIKit

/// The safety net of a set: brings the sound back when it stops by itself,
/// warns about the battery and the heat before they end the party, and does
/// not let the music run out.
@MainActor
@Observable
final class SafetyController {
    enum Level { case notice, warning, critical }

    /// Something the DJ should know about the iPad or the sound.
    struct Alert: Identifiable, Equatable {
        let id: String
        let level: Level
        let icon: String
        let text: String
        /// Offers to take the sound back by hand.
        var offersWake = false
    }

    /// Watch that the music does not run out.
    var watchesSilence = UserDefaults.standard.object(forKey: watchKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(watchesSilence, forKey: watchKey) }
    }
    /// Act without asking when it is about to: bring in the other deck, or
    /// hold the music in a loop.
    var rescuesAutomatically = UserDefaults.standard.object(forKey: rescueKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(rescuesAutomatically, forKey: rescueKey) }
    }

    private(set) var alerts: [Alert] = []
    /// How close the music is to running out.
    private(set) var silence: SilenceGuard.Verdict = .fine
    /// What the last rescue did, for a while after it.
    private(set) var rescueNote: String?
    /// 0…1, or nil where the system does not say.
    private(set) var batteryLevel: Double?
    private(set) var isCharging = false
    private(set) var thermalState: ProcessInfo.ThermalState = .nominal
    /// The DJ said to let this track end.
    private(set) var isLettingEnd = false

    /// Whether the warning about the end of the music should be on screen.
    var showsSilenceWarning: Bool {
        guard !isLettingEnd else { return false }
        switch silence {
        case .fine: return false
        case .endingSoon, .rescue, .silent: return !isRescued
        }
    }

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private weak var automix: AutomixController?
    @ObservationIgnored private weak var sessions: SessionController?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ticks = 0
    /// Alerts the DJ closed; they come back if the trouble does.
    @ObservationIgnored private var dismissed: Set<String> = []
    /// The rescue of the track now ending was already carried out.
    private var isRescued = false
    @ObservationIgnored private var isPreparing = false
    @ObservationIgnored private var fade: (target: Float, step: Float)?
    @ObservationIgnored private var noteExpiry = Date.distantPast
    @ObservationIgnored private var knownRecoveries = 0

    private static let interval = 0.1

    func attach(mixer: MixerEngine, library: LibraryModel, automix: AutomixController, sessions: SessionController) {
        guard timer == nil else { return }
        self.mixer = mixer
        self.library = library
        self.automix = automix
        self.sessions = sessions
        UIDevice.current.isBatteryMonitoringEnabled = true
        checkPower()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: - What the DJ can do

    func dismiss(_ alert: Alert) {
        dismissed.insert(alert.id)
        alerts.removeAll { $0.id == alert.id }
    }

    /// Lets the track that is ending end: no warning and no rescue for it.
    func letEnd() {
        isLettingEnd = true
    }

    /// Saves the music now, whatever the automatic rescue is set to.
    func rescueNow() {
        switch silence {
        case .endingSoon(let deck, _), .rescue(let deck), .silent(let deck):
            rescue(from: deck)
        case .fine:
            break
        }
    }

    /// Takes the sound back after a call or an alarm.
    func wakeSound() {
        mixer?.wake()
        checkEngine()
    }

    /// Called when the app comes back to the front.
    func appBecameActive() {
        mixer?.wake()
    }

    // MARK: - Watching

    private func tick() {
        ticks += 1
        advanceFade()
        if ticks % 3 == 0 { watchSilence() }
        if ticks % 20 == 0 {
            checkEngine()
            checkPower()
        }
        if rescueNote != nil, Date() > noteExpiry { rescueNote = nil }
    }

    private func watchSilence() {
        guard let mixer, watchesSilence, automix?.isRunning != true, sessions?.replaying == nil else {
            if silence != .fine { silence = .fine }
            isRescued = false
            isLettingEnd = false
            return
        }
        let states = mixer.decks.map { deck -> SilenceGuard.DeckState in
            let speed = Double(max(deck.tempoRatio, 0.1))
            let remaining = max(deck.duration - deck.livePosition(), 0) / speed
            return SilenceGuard.DeckState(
                isPlaying: deck.isPlaying, hasTrack: deck.hasTrack,
                remaining: deck.isLooping ? .infinity : remaining
            )
        }
        let verdict = SilenceGuard.verdict(decks: states)
        if verdict != silence { silence = verdict }

        switch verdict {
        case .fine:
            // The danger is over: ready for the next time.
            if isRescued { isRescued = false }
            if isLettingEnd { isLettingEnd = false }
            isPreparing = false
        case .endingSoon(let deck, let seconds):
            guard rescuesAutomatically, !isLettingEnd, !isRescued else { return }
            // Have something ready to bring in before it is urgent.
            if seconds < 22 { prepare(after: deck) }
        case .rescue(let deck):
            guard rescuesAutomatically, !isLettingEnd, !isRescued else { return }
            rescue(from: deck)
        case .silent:
            // Never start music by itself once it has stopped: the party may
            // be over. The warning offers to.
            break
        }
    }

    /// Loads a track that goes with the one ending on the other deck, if
    /// that deck is empty.
    private func prepare(after index: Int) {
        guard let mixer, let library, !isPreparing else { return }
        let other = mixer.decks[1 - index]
        guard !other.hasTrack, !other.isLoading, let track = pick(after: mixer.decks[index]) else { return }
        isPreparing = true
        Task { await library.load(track, into: other) }
    }

    /// A track to follow the one on `deck`: one that mixes with it and has
    /// not been played tonight if there is one, otherwise the one that has
    /// gone longest without playing.
    private func pick(after deck: Deck) -> Track? {
        guard let library else { return nil }
        let onDecks = Set(library.deckTrackIDs.values)
        let recently = Date().addingTimeInterval(-6 * 3600)
        func isFresh(_ track: Track) -> Bool { (track.lastPlayed ?? .distantPast) < recently }

        if let bpm = deck.analysis?.bpm {
            let matches = library.library.suggestions(
                bpm: bpm, key: deck.analysis?.key, excluding: onDecks, limit: 20
            ).map(\.track)
            if let track = matches.first(where: isFresh) ?? matches.first { return track }
        }
        return library.library.tracks
            .filter { !onDecks.contains($0.id) }
            .min { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) }
    }

    // MARK: - Rescue

    private func rescue(from index: Int) {
        guard let mixer else { return }
        isRescued = true
        let ending = mixer.decks[index]
        let other = mixer.decks[1 - index]

        if other.hasTrack, !other.isLoading {
            bringIn(other, mixer: mixer)
        } else if ending.isPlaying {
            // Nothing to bring in yet: hold the music in a loop.
            if !ending.isLooping {
                ending.setLoopBeats(8)
                ending.toggleLoop()
            }
            show(String(localized: "Rescate: bucle en el deck \(ending.name). Carga otra pista y mézclala."))
            mixer.announce(String(localized: "Rescate. Bucle en el deck \(ending.name)."))
            if !other.isLoading { loadAndWait(on: other, after: ending, plays: false) }
        } else {
            // Already silent, and the DJ asked: load something and play it.
            loadAndWait(on: other, after: ending, plays: true)
        }
    }

    /// Starts `deck` and moves the crossfader to its side over four seconds.
    private func bringIn(_ deck: Deck, mixer: MixerEngine) {
        // A track left at its end, or never started, begins where it should.
        let remaining = deck.duration - deck.livePosition()
        if !deck.isPlaying, remaining < 30 || deck.position == 0 {
            deck.seek(to: min(deck.cuePoint, max(deck.duration - 30, 0)))
        }
        if deck.faderPosition < 0.7 { deck.setFaderPosition(1) }
        if !deck.isPlaying { deck.togglePlay() }
        let target: Float = deck.index == 0 ? -1 : 1
        let distance = target - mixer.crossfader
        fade = (target, distance / Float(4 / Self.interval))
        show(String(localized: "Rescate: entró el deck \(deck.name)."))
        mixer.announce(String(localized: "Rescate. Entra el deck \(deck.name)."))
    }

    private func loadAndWait(on deck: Deck, after ending: Deck, plays: Bool) {
        guard let library, let mixer, let track = pick(after: ending) else {
            if plays { show(String(localized: "No hay pistas en la biblioteca para seguir.")) }
            return
        }
        Task { [weak self] in
            guard await library.load(track, into: deck) else { return }
            if plays {
                self?.bringIn(deck, mixer: mixer)
            } else {
                self?.show(String(localized: "Pista lista en el deck \(deck.name): dale a play cuando quieras."))
            }
        }
    }

    private func advanceFade() {
        guard let fade, let mixer else { return }
        let next = mixer.crossfader + fade.step
        let arrived = fade.step == 0 || (fade.step > 0 ? next >= fade.target : next <= fade.target)
        mixer.setCrossfader(arrived ? fade.target : next)
        if arrived { self.fade = nil }
    }

    private func show(_ note: String) {
        rescueNote = note
        noteExpiry = Date().addingTimeInterval(8)
    }

    // MARK: - Sound and power

    private func checkEngine() {
        guard let mixer else { return }
        mixer.recoverIfNeeded()
        if mixer.recoveries != knownRecoveries {
            knownRecoveries = mixer.recoveries
            show(String(localized: "El sonido se cortó y se recuperó solo."))
        }
        var found: [Alert] = []
        if mixer.isInterrupted {
            found.append(Alert(
                id: "interrupted", level: .critical, icon: "phone.fill",
                text: String(localized: "Otra app tiene el sonido (una llamada o una alarma). Vuelve solo al terminar."),
                offersWake: true
            ))
        } else if mixer.wantsRunning, !mixer.isRunning {
            found.append(Alert(
                id: "engine", level: .critical, icon: "speaker.slash.fill",
                text: String(localized: "Sin sonido. Lo estoy intentando recuperar: revisa el cable de la controladora.")
            ))
        }
        replace(["interrupted", "engine"], with: found)
    }

    private func checkPower() {
        let device = UIDevice.current
        let level = device.batteryLevel
        batteryLevel = level >= 0 ? Double(level) : nil
        isCharging = device.batteryState == .charging || device.batteryState == .full
        thermalState = ProcessInfo.processInfo.thermalState

        var found: [Alert] = []
        if let batteryLevel, !isCharging {
            let percent = "\(Int((batteryLevel * 100).rounded())) %"
            if batteryLevel <= 0.10 {
                found.append(Alert(
                    id: "battery-critical", level: .critical, icon: "battery.0percent",
                    text: String(localized: "Batería al \(percent): enchufa el iPad ya o la música se corta.")
                ))
            } else if batteryLevel <= 0.20 {
                found.append(Alert(
                    id: "battery-low", level: .warning, icon: "battery.25percent",
                    text: String(localized: "Batería al \(percent) y sin cargar: enchufa el iPad.")
                ))
            }
        }
        switch thermalState {
        case .critical:
            found.append(Alert(
                id: "heat-critical", level: .critical, icon: "thermometer.sun.fill",
                text: String(localized: "El iPad está muy caliente y el sistema puede cortar el sonido: ponlo a la sombra y con aire.")
            ))
        case .serious:
            found.append(Alert(
                id: "heat", level: .warning, icon: "thermometer.medium",
                text: String(localized: "El iPad se está calentando: quítalo del sol, baja el brillo y sácalo de la funda.")
            ))
        default:
            break
        }
        if mixer?.recorder.isRecording == true, let free = Self.freeBytes(), free < 300_000_000 {
            found.append(Alert(
                id: "disk", level: .warning, icon: "externaldrive.badge.exclamationmark",
                text: String(localized: "Queda muy poco espacio en el iPad: la grabación puede cortarse.")
            ))
        }
        replace(["battery-critical", "battery-low", "heat-critical", "heat", "disk"], with: found)
    }

    /// Swaps the alerts of one family for what was found now, leaving out
    /// the ones the DJ already closed.
    private func replace(_ family: [String], with found: [Alert]) {
        let current = Set(found.map(\.id))
        // A trouble that went away may be told again if it comes back.
        for id in family where !current.contains(id) { dismissed.remove(id) }
        let next = alerts.filter { !family.contains($0.id) } + found.filter { !dismissed.contains($0.id) }
        if next != alerts { alerts = next }
    }

    static func freeBytes() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }
}

private let watchKey = "safetyWatchesSilence"
private let rescueKey = "safetyRescues"
