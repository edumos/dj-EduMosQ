import Analysis
import AudioEngine
import Foundation
import Observation

/// Two tricks made of stems that take one touch: karaoke (the song without
/// its singer, with the words on the screens) and a mashup (the voice of one
/// deck over the music of the other).
@MainActor
@Observable
final class StemShowController {
    /// The deck whose singer has been taken out for the room to sing.
    private(set) var karaokeDeck: Int?
    /// The deck that gives its voice to the other deck's music.
    private(set) var mashupVoiceDeck: Int?
    /// What the DJ should know about the trick that is running.
    private(set) var note: String?

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var stage: StageController?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lyricsWereOn = false
    /// What was on the decks when the trick started.
    @ObservationIgnored private var identities: [String] = []

    func attach(mixer: MixerEngine, stage: StageController) {
        self.mixer = mixer
        self.stage = stage
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    // MARK: - Karaoke

    func toggleKaraoke(on deck: Deck) {
        if karaokeDeck == deck.index {
            endKaraoke(restoring: true)
            return
        }
        guard deck.hasStems, let mixer, let stage else { return }
        endMashup(restoring: true)
        endKaraoke(restoring: true)
        deck.setStems(drums: 1, bass: 1, vocals: 0, other: 1)
        lyricsWereOn = stage.showsLyrics
        stage.showsLyrics = true
        stage.karaokeDeck = deck.index
        karaokeDeck = deck.index
        identities = mixer.decks.map(Self.identity)
        note = stage.lyricsByDeck[deck.index] == nil
            ? String(localized: "Esta canción no tiene letra: pon un archivo .lrc con su mismo nombre junto a ella.")
            : nil
    }

    private func endKaraoke(restoring: Bool) {
        guard let index = karaokeDeck else { return }
        karaokeDeck = nil
        note = nil
        stage?.karaokeDeck = nil
        stage?.showsLyrics = lyricsWereOn
        if restoring, let mixer, mixer.decks.indices.contains(index) { mixer.decks[index].resetStems() }
    }

    // MARK: - Mashup

    /// Whether the two decks can be put together.
    func canMash(voiceFrom deck: Deck) -> Bool {
        guard let mixer, mixer.decks.count == 2 else { return false }
        return deck.hasStems && mixer.decks[1 - deck.index].hasStems
    }

    func toggleMashup(voiceFrom deck: Deck) {
        if mashupVoiceDeck == deck.index {
            endMashup(restoring: true)
            return
        }
        guard let mixer, canMash(voiceFrom: deck) else { return }
        let music = mixer.decks[1 - deck.index]
        endKaraoke(restoring: true)
        endMashup(restoring: true)

        deck.setStems(drums: 0, bass: 0, vocals: 1, other: 0)
        music.setStems(drums: 1, bass: 1, vocals: 0, other: 1)

        // Whichever is already sounding sets the pace for the other.
        let (leader, follower) = deck.isPlaying && !music.isPlaying ? (deck, music) : (music, deck)
        var matched = false
        if follower.canSync(to: leader) {
            // Key lock keeps the follower in its key at the new tempo.
            follower.setKeyLock(true)
            follower.sync(to: leader)
            matched = true
        }
        if leader.isPlaying, !follower.isPlaying { follower.togglePlay() }
        mixer.setCrossfader(0)

        mashupVoiceDeck = deck.index
        identities = mixer.decks.map(Self.identity)
        note = Self.advice(voice: deck, music: music, matched: matched)
        if let note { mixer.announce(note) }
    }

    private static func advice(voice: Deck, music: Deck, matched: Bool) -> String? {
        guard matched else {
            return String(localized: "No se pudieron igualar los tempos: la voz puede ir fuera de ritmo.")
        }
        if let a = voice.analysis?.key, let b = music.analysis?.key, !a.isCompatible(with: b) {
            return String(localized: "Las tonalidades no combinan: la voz puede sonar desafinada sobre esta música.")
        }
        return nil
    }

    private func endMashup(restoring: Bool) {
        guard mashupVoiceDeck != nil else { return }
        mashupVoiceDeck = nil
        note = nil
        if restoring, let mixer { mixer.decks.forEach { $0.resetStems() } }
    }

    // MARK: - Keeping up

    /// A trick ends by itself when its track leaves the deck, or when the
    /// DJ moves the stems another way.
    private func check() {
        guard let mixer, karaokeDeck != nil || mashupVoiceDeck != nil else { return }
        let now = mixer.decks.map(Self.identity)
        if let index = karaokeDeck {
            if now[index] != identities[index] {
                endKaraoke(restoring: false)
            } else if mixer.decks[index].vocalsLevel > 0.5 {
                endKaraoke(restoring: false)
            }
        }
        if let index = mashupVoiceDeck {
            let voice = mixer.decks[index]
            let music = mixer.decks[1 - index]
            if now != identities {
                // The deck that kept its track gets all of it back.
                for deck in mixer.decks where now[deck.index] == identities[deck.index] { deck.resetStems() }
                endMashup(restoring: false)
            } else if voice.drumsLevel > 0.5 || music.vocalsLevel > 0.5 {
                endMashup(restoring: false)
            }
        }
    }

    private static func identity(_ deck: Deck) -> String {
        "\(deck.title ?? "")#\(deck.duration)"
    }
}
