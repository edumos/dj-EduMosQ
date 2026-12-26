import Analysis
import AudioEngine
import Foundation
import Observation

/// Watches the two decks and says how and when to mix from the one that is
/// playing into the one that is waiting. Can also start the waiting deck by
/// itself on the next phrase.
@MainActor
@Observable
final class TransitionAssistant {
    /// Where to draw the entry points on a deck's overview.
    struct Markers: Equatable {
        var deck: Int
        var nextPhrase: TimeInterval?
        var lastEntry: TimeInterval?
    }

    /// Advice for the current pair, or nil unless exactly one deck is playing
    /// and the other has a track waiting.
    private(set) var advice: TransitionAdvice?
    private(set) var outgoingIndex: Int?
    private(set) var incomingIndex: Int?
    /// Changes only when a phrase starts, so the overviews need not redraw
    /// on every update.
    private(set) var markers: Markers?
    /// The waiting deck starts by itself when the next phrase begins.
    private(set) var isArmed = false
    private(set) var phraseBeats = 32

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var previousBeatsToPhrase: Double?
    private static let phraseKey = "transitionPhraseBeats"

    func attach(mixer: MixerEngine) {
        self.mixer = mixer
        let saved = UserDefaults.standard.integer(forKey: Self.phraseKey)
        if saved == 16 || saved == 32 { phraseBeats = saved }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func setPhraseBeats(_ beats: Int) {
        phraseBeats = beats
        UserDefaults.standard.set(beats, forKey: Self.phraseKey)
        previousBeatsToPhrase = nil
    }

    func setArmed(_ armed: Bool) {
        isArmed = armed && advice?.beatsToNextPhrase != nil
        previousBeatsToPhrase = nil
    }

    /// Matches the waiting deck's tempo and beats to the playing one.
    func matchTempo() {
        guard let mixer, let outgoingIndex, let incomingIndex else { return }
        mixer.decks[incomingIndex].sync(to: mixer.decks[outgoingIndex])
    }

    private func tick() {
        guard let mixer, mixer.decks.count == 2 else { return }
        let playing = mixer.decks.filter { $0.isPlaying && $0.hasTrack }
        guard playing.count == 1, let outgoing = playing.first else {
            clear()
            return
        }
        let incoming = mixer.decks[1 - outgoing.index]
        guard incoming.hasTrack else {
            clear()
            return
        }

        let current = TransitionAdvisor.advise(
            outgoing: Self.snapshot(outgoing), incoming: Self.snapshot(incoming), phraseBeats: phraseBeats
        )
        announce(current, mixer: mixer)
        if isArmed { fireIfPhraseStarts(current, outgoing: outgoing, incoming: incoming) }
        previousBeatsToPhrase = current.beatsToNextPhrase

        if advice != current { advice = current }
        if outgoingIndex != outgoing.index { outgoingIndex = outgoing.index }
        if incomingIndex != incoming.index { incomingIndex = incoming.index }
        let currentMarkers = Markers(
            deck: outgoing.index, nextPhrase: current.nextPhraseTime, lastEntry: current.lastEntryTime
        )
        if markers != currentMarkers { markers = currentMarkers }
    }

    /// Tells the DJ, through the headphones, when a phrase that matters is
    /// eight beats away: the one the waiting deck will start on, or the last
    /// one that leaves room to mix.
    private func announce(_ current: TransitionAdvice, mixer: MixerEngine) {
        guard let beats = current.beatsToNextPhrase, let previous = previousBeatsToPhrase,
              previous > 8, beats <= 8
        else { return }
        if isArmed {
            mixer.announce(String(localized: "Entra en ocho"))
        } else if let next = current.nextPhraseTime, let last = current.lastEntryTime, abs(next - last) < 0.01 {
            mixer.announce(String(localized: "Última frase en ocho"))
        }
    }

    /// Starts the waiting deck when the countdown reaches the phrase, or has
    /// just wrapped past it. Syncing lines the beats up exactly.
    private func fireIfPhraseStarts(_ current: TransitionAdvice, outgoing: Deck, incoming: Deck) {
        guard let beats = current.beatsToNextPhrase, let seconds = current.secondsToNextPhrase else {
            isArmed = false
            return
        }
        let wrapped = previousBeatsToPhrase.map { beats > $0 + Double(phraseBeats) / 2 } ?? false
        guard seconds <= 0.02 || wrapped else { return }
        isArmed = false
        if incoming.canSync(to: outgoing) { incoming.sync(to: outgoing) }
        if !incoming.isPlaying { incoming.togglePlay() }
    }

    private func clear() {
        if advice != nil { advice = nil }
        if outgoingIndex != nil { outgoingIndex = nil }
        if incomingIndex != nil { incomingIndex = nil }
        if markers != nil { markers = nil }
        if isArmed { isArmed = false }
        previousBeatsToPhrase = nil
    }

    private static func snapshot(_ deck: Deck) -> TransitionDeck {
        TransitionDeck(
            position: deck.livePosition(),
            duration: deck.duration,
            bpm: deck.analysis?.bpm,
            firstBeat: deck.analysis?.firstBeatOffset ?? 0,
            tempoRatio: Double(deck.tempoRatio),
            keyLock: deck.keyLockEnabled,
            key: deck.analysis?.key
        )
    }
}
