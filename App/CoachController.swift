import Analysis
import AudioEngine
import Foundation
import Observation

/// Runs the learning exercises: feeds the decks' state to `MixCoach` while
/// an exercise is open and remembers the best score of each.
@MainActor
@Observable
final class CoachController {
    private(set) var challenge = CoachChallenge.matchTempo
    private(set) var status: CoachStatus?
    private(set) var bestScores: [String: Int] = [:]

    @ObservationIgnored private var coach = MixCoach(challenge: .matchTempo)
    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTick: TimeInterval = 0
    private static let scoresKey = "coachBestScores"

    func attach(mixer: MixerEngine) {
        self.mixer = mixer
        bestScores = UserDefaults.standard.dictionary(forKey: Self.scoresKey) as? [String: Int] ?? [:]
    }

    func bestScore(for challenge: CoachChallenge) -> Int? {
        bestScores[challenge.rawValue]
    }

    /// Starts, or restarts, an exercise.
    func start(_ challenge: CoachChallenge) {
        self.challenge = challenge
        coach = MixCoach(challenge: challenge)
        status = coach.status
        lastTick = ProcessInfo.processInfo.systemUptime
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        status = nil
    }

    private func tick() {
        guard let mixer, mixer.decks.count == 2 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastTick
        lastTick = now

        // Equal-power crossfader, as in the audio engine.
        let fade = Double(mixer.crossfader + 1) / 2
        let crossfade = [cos(fade * .pi / 2), sin(fade * .pi / 2)]
        let decks = mixer.decks.map { deck in
            CoachDeck(
                isPlaying: deck.isPlaying && deck.hasTrack,
                position: deck.livePosition(),
                bpm: deck.analysis?.bpm,
                firstBeat: deck.analysis?.firstBeatOffset ?? 0,
                tempoRatio: Double(deck.tempoRatio),
                level: Double(deck.faderPosition) * crossfade[deck.index]
            )
        }
        coach.update(decks: decks, elapsed: elapsed)
        if status != coach.status { status = coach.status }

        if case .passed(let score) = coach.status.phase, score > (bestScores[challenge.rawValue] ?? -1) {
            bestScores[challenge.rawValue] = score
            UserDefaults.standard.set(bestScores, forKey: Self.scoresKey)
        }
    }
}
