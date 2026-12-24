import AudioEngine
import Foundation
import MusicLibrary
import Observation

/// Runs automix: feeds the decks' state to the `Automix` logic ten times a
/// second and carries out what it asks for.
@MainActor
@Observable
final class AutomixController {
    private(set) var automix = Automix()
    /// Play the queue in random order. Applies the next time automix starts.
    var shuffles = false

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private var timer: Timer?

    var isRunning: Bool { automix.isRunning }

    var upNext: Track? {
        automix.upNext.flatMap { library?.library.track($0) }
    }

    var transitionSeconds: Double {
        get { automix.settings.transitionSeconds }
        set { automix.settings.transitionSeconds = newValue }
    }

    var matchesTempo: Bool {
        get { automix.settings.matchesTempo }
        set { automix.settings.matchesTempo = newValue }
    }

    func attach(mixer: MixerEngine, library: LibraryModel) {
        self.mixer = mixer
        self.library = library
    }

    /// Starts playing `tracks` one after another.
    func start(with tracks: [Track]) {
        guard let mixer else { return }
        // What is already on the decks does not need to play again right away.
        let onDecks = Set(library?.deckTrackIDs.values.map { $0 } ?? [])
        var queue = tracks.map(\.id).filter { !onDecks.contains($0) || !mixer.decks.contains(where: \.isPlaying) }
        if shuffles { queue.shuffle() }
        perform(automix.start(queue: queue, decks: deckStates(mixer)))
        guard automix.isRunning, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        automix.stop()
        timer?.invalidate()
        timer = nil
    }

    func skip() {
        automix.skip()
    }

    private func tick() {
        guard let mixer else { return }
        perform(automix.tick(decks: deckStates(mixer)))
        if !automix.isRunning { stop() }
    }

    private func deckStates(_ mixer: MixerEngine) -> [AutomixDeckState] {
        mixer.decks.map { deck in
            let left = max(deck.duration - deck.livePosition(), 0) / Double(max(deck.tempoRatio, 0.1))
            return AutomixDeckState(isPlaying: deck.isPlaying, remaining: deck.hasTrack ? left : 0)
        }
    }

    private func perform(_ commands: [AutomixCommand]) {
        guard let mixer, let library else { return }
        for command in commands {
            switch command {
            case .load(let id, let index):
                let deck = mixer.decks[index]
                guard let track = library.library.track(id) else {
                    automix.loadFinished(track: id, deck: index, success: false)
                    continue
                }
                Task { [weak self] in
                    let success = await library.load(track, into: deck)
                    self?.automix.loadFinished(track: id, deck: index, success: success)
                }

            case .play(let index, let matching):
                let deck = mixer.decks[index]
                // Start from the track's cue point if it has one.
                if deck.cuePoint > 0, deck.position == 0 { deck.seek(to: deck.cuePoint) }
                if let matching { deck.sync(to: mixer.decks[matching]) }
                if !deck.isPlaying { deck.togglePlay() }

            case .pause(let index):
                let deck = mixer.decks[index]
                if deck.isPlaying { deck.togglePlay() }

            case .crossfader(let position):
                mixer.setCrossfader(position)
            }
        }
    }
}
