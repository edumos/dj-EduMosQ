import Analysis
import AudioEngine
import Foundation
import MusicLibrary
import Observation

/// Records every move of a mix alongside its audio, and plays recorded
/// sessions back on the real decks.
///
/// A session is logged whenever the mixer is recording audio. Thirty times a
/// second the state of the mixer is compared with the previous look, and what
/// changed is written down.
@MainActor
@Observable
final class SessionController {
    static let folderName = "Sesiones"

    private(set) var sessions: [MixSession] = []
    /// How the DJ mixes, learned from the sessions they recorded by hand.
    /// `nil` until there are enough transitions to go by.
    private(set) var taste: MixTaste?
    /// Tells whether Automix is doing the mixing, so that sessions it made
    /// are not taken for the DJ's own style.
    @ObservationIgnored var isAutomixRunning: (() -> Bool)?
    private(set) var lastError: String?

    /// The session being played back, if any.
    private(set) var replaying: MixSession?
    private(set) var replayElapsed: TimeInterval = 0
    private(set) var isPreparingReplay = false

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private var timer: Timer?

    // Recording.
    @ObservationIgnored private var recording: MixSession?
    @ObservationIgnored private var recordingStart: TimeInterval = 0
    @ObservationIgnored private var previous: MixSnapshot?
    @ObservationIgnored private var previousTime: TimeInterval = 0

    // Replay.
    @ObservationIgnored private var replayStart: TimeInterval = 0
    @ObservationIgnored private var nextEvent = 0
    @ObservationIgnored private var loadingDecks: Set<Int> = []
    @ObservationIgnored private var deferred: [Int: [SessionEvent]] = [:]
    @ObservationIgnored private var replayStartedRecording = false
    @ObservationIgnored private var replayGeneration = 0

    static var folderURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return documents.appendingPathComponent(folderName, isDirectory: true)
    }

    func attach(mixer: MixerEngine, library: LibraryModel) {
        self.mixer = mixer
        self.library = library
        reload()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: - Storage

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.folderURL, includingPropertiesForKeys: nil
        )) ?? []
        let decoder = JSONDecoder()
        sessions = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(MixSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
        refreshTaste()
    }

    /// Studies the sessions again, e.g. after recording another one.
    func refreshTaste() {
        let library = library?.library
        taste = StyleLearner.taste(from: sessions) { id in library?.track(id)?.analysis?.bpm }
    }

    /// Brings back the sessions of a backup that are not here already.
    func restore(_ saved: [MixSession]) {
        let known = Set(sessions.map(\.id))
        try? FileManager.default.createDirectory(at: Self.folderURL, withIntermediateDirectories: true)
        for session in saved where !known.contains(session.id) {
            try? JSONEncoder().encode(session).write(to: fileURL(for: session), options: .atomic)
        }
        reload()
    }

    private func fileURL(for session: MixSession) -> URL {
        Self.folderURL.appendingPathComponent("\(session.id.uuidString).json")
    }

    private func save(_ session: MixSession) {
        do {
            try FileManager.default.createDirectory(at: Self.folderURL, withIntermediateDirectories: true)
            try JSONEncoder().encode(session).write(to: fileURL(for: session), options: .atomic)
            sessions.insert(session, at: 0)
            lastError = nil
            refreshTaste()
        } catch {
            lastError = String(localized: "No se pudo guardar la sesión: \(error.localizedDescription)")
        }
    }

    func delete(_ session: MixSession) {
        try? FileManager.default.removeItem(at: fileURL(for: session))
        sessions.removeAll { $0.id == session.id }
        refreshTaste()
    }

    /// Titles of the session's tracks, for display.
    func trackTitles(of session: MixSession) -> [String] {
        session.trackIDs.map { library?.library.track($0)?.title ?? String(localized: "Pista eliminada") }
    }

    // MARK: - Timer

    private func tick() {
        guard let mixer else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if replaying != nil, !isPreparingReplay { advanceReplay(mixer, now: now) }
        log(mixer, now: now)
    }

    // MARK: - Recording

    private func log(_ mixer: MixerEngine, now: TimeInterval) {
        let isRecording = mixer.recorder.isRecording
        if isRecording, recording == nil {
            let start = snapshot(mixer)
            recording = MixSession(date: Date(), start: start)
            recordingStart = now
            previous = start
            previousTime = now
        } else if !isRecording, var finished = recording {
            recording = nil
            previous = nil
            finished.duration = now - recordingStart
            finished.audioFileName = mixer.recorder.lastFileURL?.lastPathComponent
            save(finished)
        } else if isRecording, let before = previous {
            // A replay or Automix moving the controls is not the DJ mixing.
            if recording?.usedAutomix != true, replaying != nil || isAutomixRunning?() == true {
                recording?.usedAutomix = true
            }
            let current = snapshot(mixer)
            let events = MixSession.changes(
                from: before, to: current, time: now - recordingStart, elapsed: now - previousTime
            )
            if !events.isEmpty { recording?.events.append(contentsOf: events) }
            previous = current
            previousTime = now
        }
    }

    private func snapshot(_ mixer: MixerEngine) -> MixSnapshot {
        var mix = MixSnapshot(decks: mixer.decks.map { deck in
            var state = DeckSnapshot()
            state.trackID = deck.hasTrack ? library?.deckTrackIDs[deck.index] : nil
            state.isPlaying = deck.isPlaying
            state.position = deck.livePosition()
            state.tempoSlider = deck.tempoSlider
            state.tempoRange = deck.tempoRange.rawValue
            state.keyLock = deck.keyLockEnabled
            state.trim = deck.trimKnob
            state.eqLow = deck.eqLow
            state.eqMid = deck.eqMid
            state.eqHigh = deck.eqHigh
            state.filter = deck.filterKnob
            state.fader = deck.faderPosition
            state.loopStart = deck.loopRange?.lowerBound
            state.loopEnd = deck.loopRange?.upperBound
            state.effect = Int(deck.effect.rawValue)
            state.effectEnabled = deck.effectEnabled
            state.effectAmount = deck.effectAmount
            state.effectBeats = deck.effectBeats
            state.drums = deck.drumsLevel
            state.melody = deck.melodyLevel
            return state
        })
        mix.crossfader = mixer.crossfader
        mix.master = mixer.masterGain
        mix.graphicEQ = mixer.graphicEQ
        mix.graphicEQEnabled = mixer.graphicEQEnabled
        return mix
    }

    // MARK: - Replay

    /// Puts the decks as they were when `session` started and plays it back.
    /// With `recordingAudio`, the result is recorded as a new mix.
    func replay(_ session: MixSession, recordingAudio: Bool) {
        guard let mixer, let library, replaying == nil else { return }
        guard session.start.decks.count == mixer.decks.count else {
            lastError = String(localized: "La sesión no coincide con los decks de esta versión.")
            return
        }
        if mixer.recorder.isRecording { mixer.toggleRecording() }
        replayGeneration += 1
        let generation = replayGeneration
        replaying = session
        replayElapsed = 0
        isPreparingReplay = true
        nextEvent = 0
        loadingDecks = []
        deferred = [:]
        replayStartedRecording = false
        lastError = nil

        Task { [weak self] in
            for (deck, state) in zip(mixer.decks, session.start.decks) {
                if deck.isPlaying { deck.togglePlay() }
                if let id = state.trackID {
                    guard let track = library.library.track(id), await library.load(track, into: deck) else {
                        self?.failReplay(String(localized: "Falta una de las pistas de la sesión en la biblioteca."), generation)
                        return
                    }
                } else {
                    deck.unload()
                }
            }
            guard let self, self.replayGeneration == generation, self.replaying != nil else { return }
            self.begin(session, mixer: mixer, recordingAudio: recordingAudio)
        }
    }

    private func failReplay(_ message: String, _ generation: Int) {
        guard replayGeneration == generation else { return }
        replaying = nil
        isPreparingReplay = false
        lastError = message
    }

    private func begin(_ session: MixSession, mixer: MixerEngine, recordingAudio: Bool) {
        mixer.setCrossfader(session.start.crossfader)
        mixer.setMasterGain(session.start.master)
        mixer.setGraphicEQ(session.start.graphicEQ)
        mixer.setGraphicEQEnabled(session.start.graphicEQEnabled)
        for (deck, state) in zip(mixer.decks, session.start.decks) {
            apply(state, to: deck)
        }
        if recordingAudio, !mixer.recorder.isRecording {
            mixer.toggleRecording()
            replayStartedRecording = mixer.recorder.isRecording
        }
        // Decks that were already playing start together, as late as possible.
        for (deck, state) in zip(mixer.decks, session.start.decks) where state.isPlaying && !deck.isPlaying {
            deck.togglePlay()
        }
        replayStart = ProcessInfo.processInfo.systemUptime
        isPreparingReplay = false
    }

    private func apply(_ state: DeckSnapshot, to deck: Deck) {
        if let range = Deck.TempoRange(rawValue: state.tempoRange) { deck.setTempoRange(range) }
        deck.setTempoSlider(state.tempoSlider)
        deck.setKeyLock(state.keyLock)
        deck.setTrimKnob(state.trim)
        deck.setEQ(.low, state.eqLow)
        deck.setEQ(.mid, state.eqMid)
        deck.setEQ(.high, state.eqHigh)
        deck.setFilterKnob(state.filter)
        deck.setFaderPosition(state.fader)
        if let effect = Deck.Effect(rawValue: Int32(state.effect)) { deck.setEffect(effect) }
        deck.setEffectAmount(state.effectAmount)
        deck.setEffectBeats(state.effectBeats)
        deck.setEffectEnabled(state.effectEnabled)
        deck.setDrumsLevel(state.drums)
        deck.setMelodyLevel(state.melody)
        guard deck.hasTrack else { return }
        deck.exitLoop()
        deck.seek(to: state.position)
        if let start = state.loopStart, let end = state.loopEnd { deck.restoreLoop(from: start, to: end) }
    }

    private func advanceReplay(_ mixer: MixerEngine, now: TimeInterval) {
        guard let session = replaying else { return }
        let elapsed = now - replayStart
        replayElapsed = min(elapsed, session.duration)
        while nextEvent < session.events.count, session.events[nextEvent].time <= elapsed {
            let event = session.events[nextEvent]
            nextEvent += 1
            // What happens to a deck while its track loads waits for it.
            if let index = deckIndex(of: event), loadingDecks.contains(index), event.kind != .load {
                deferred[index, default: []].append(event)
            } else {
                perform(event, mixer: mixer)
            }
        }
        if elapsed >= session.duration, nextEvent >= session.events.count { finishReplay(stoppingDecks: false) }
    }

    private func deckIndex(of event: SessionEvent) -> Int? {
        switch event.kind {
        case .crossfader, .master, .graphicBand, .graphicEnabled: nil
        default: event.index
        }
    }

    private func perform(_ event: SessionEvent, mixer: MixerEngine) {
        let value = Float(event.value)
        switch event.kind {
        case .crossfader: mixer.setCrossfader(value)
        case .master: mixer.setMasterGain(value)
        case .graphicEnabled: mixer.setGraphicEQEnabled(event.value != 0)
        case .graphicBand:
            if let band = event.index { mixer.setGraphicEQBand(band, decibels: value) }
        default:
            guard let index = event.index, mixer.decks.indices.contains(index) else { return }
            perform(event, on: mixer.decks[index], mixer: mixer)
        }
    }

    private func perform(_ event: SessionEvent, on deck: Deck, mixer: MixerEngine) {
        let value = Float(event.value)
        switch event.kind {
        case .load: load(event, on: deck, mixer: mixer)
        case .play:
            if !deck.isPlaying {
                deck.seek(to: aligned(event, deck: deck, mixer: mixer))
                deck.togglePlay()
            }
        case .pause:
            if deck.isPlaying { deck.togglePlay() }
        case .seek: deck.seek(to: aligned(event, deck: deck, mixer: mixer))
        case .tempoSlider: deck.setTempoSlider(value)
        case .tempoRange:
            if let range = Deck.TempoRange(rawValue: value) { deck.setTempoRange(range) }
        case .keyLock: deck.setKeyLock(event.value != 0)
        case .trim: deck.setTrimKnob(value)
        case .eqLow: deck.setEQ(.low, value)
        case .eqMid: deck.setEQ(.mid, value)
        case .eqHigh: deck.setEQ(.high, value)
        case .filter: deck.setFilterKnob(value)
        case .fader: deck.setFaderPosition(value)
        case .loop:
            if let end = event.value2 { deck.restoreLoop(from: event.value, to: end) }
        case .loopOff: deck.exitLoop()
        case .effect:
            if let effect = Deck.Effect(rawValue: Int32(event.value)) { deck.setEffect(effect) }
        case .effectEnabled: deck.setEffectEnabled(event.value != 0)
        case .effectAmount: deck.setEffectAmount(value)
        case .effectBeats: deck.setEffectBeats(event.value)
        case .drums: deck.setDrumsLevel(value)
        case .melody: deck.setMelodyLevel(value)
        case .crossfader, .master, .graphicBand, .graphicEnabled: break
        }
    }

    /// Where a deck should land so it keeps its distance to the other deck,
    /// which is what keeps two beat-matched tracks together on replay.
    private func aligned(_ event: SessionEvent, deck: Deck, mixer: MixerEngine) -> TimeInterval {
        let other = mixer.decks[1 - deck.index]
        guard mixer.decks.count == 2, other.isPlaying, event.positions.count == 2 else { return event.value }
        return MixSession.alignedPosition(
            recorded: event.value, recordedOther: event.positions[other.index],
            liveOther: other.livePosition(), ratio: Double(deck.tempoRatio), otherRatio: Double(other.tempoRatio)
        ) ?? event.value
    }

    private func load(_ event: SessionEvent, on deck: Deck, mixer: MixerEngine) {
        guard let library else { return }
        guard let id = event.trackID else {
            deck.unload()
            return
        }
        guard let track = library.library.track(id) else { return }
        let index = deck.index
        let generation = replayGeneration
        loadingDecks.insert(index)
        Task { [weak self] in
            await library.load(track, into: deck)
            guard let self, self.replayGeneration == generation else { return }
            self.loadingDecks.remove(index)
            let waiting = self.deferred.removeValue(forKey: index) ?? []
            guard self.replaying != nil else { return }
            for event in waiting { self.perform(event, mixer: mixer) }
        }
    }

    /// Stops following the recording and leaves the decks as they are, for
    /// the DJ to carry on by hand.
    func takeOver() {
        finishReplay(stoppingDecks: false, keepsRecording: true)
    }

    func stopReplay() {
        finishReplay(stoppingDecks: true)
    }

    private func finishReplay(stoppingDecks: Bool, keepsRecording: Bool = false) {
        guard replaying != nil, let mixer else { return }
        replayGeneration += 1
        replaying = nil
        isPreparingReplay = false
        loadingDecks = []
        deferred = [:]
        if stoppingDecks {
            for deck in mixer.decks where deck.isPlaying { deck.togglePlay() }
        }
        if replayStartedRecording, !keepsRecording, mixer.recorder.isRecording { mixer.toggleRecording() }
        replayStartedRecording = false
    }
}
