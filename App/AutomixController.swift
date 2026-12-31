import Analysis
import AudioEngine
import Foundation
import MusicLibrary
import Observation

/// Runs automix: feeds the decks' state to the `Automix` logic twenty times a
/// second and carries out what it asks for. In DJ mode it also plans each
/// transition from the shape of the two tracks and works the mixer through it.
@MainActor
@Observable
final class AutomixController {
    private(set) var automix = Automix()
    /// Play the queue in random order. Applies the next time automix starts.
    var shuffles = false
    /// Mix like a DJ: on the phrase, with the length and technique that suit
    /// each pair of tracks. Off: a plain crossfade of a fixed length.
    var mixesLikeDJ = savedFlag(djKey) {
        didSet { UserDefaults.standard.set(mixesLikeDJ, forKey: djKey) }
    }
    /// Mix the way the DJ does in their own recorded sessions.
    var mixesLikeMe = UserDefaults.standard.bool(forKey: meKey) {
        didSet { UserDefaults.standard.set(mixesLikeMe, forKey: meKey) }
    }
    /// Where the DJ's own style comes from.
    @ObservationIgnored weak var sessions: SessionController?

    /// The style to follow, when asked to and when it is known.
    private var taste: MixTaste? { mixesLikeMe ? sessions?.taste : nil }

    /// Choose among several techniques for each mix, and vary them.
    var usesRepertoire = savedFlag(repertoireKey) {
        didSet { UserDefaults.standard.set(usesRepertoire, forKey: repertoireKey) }
    }
    /// The techniques of the mixes made since automix started, the latest last.
    @ObservationIgnored private var recentStyles: [MixPlan.Style] = []
    /// The outgoing deck's own effect, to put back after a mix that used it.
    @ObservationIgnored private var effectBefore: (effect: Deck.Effect, isOn: Bool, amount: Float, beats: Double)?
    /// The outgoing deck's loop size before a mix that rolled it.
    @ObservationIgnored private var loopBeatsBefore: Double?
    /// How many of the mix's sounds have been played.
    @ObservationIgnored private var soundsPlayed = 0
    /// Add risers, booms and sweeps of the app's own to the mixes that suit them.
    var playsSounds = savedFlag(soundsKey) {
        didSet { UserDefaults.standard.set(playsSounds, forKey: soundsKey) }
    }
    /// The deck held in a loop for the mix, and what was left of its track,
    /// in seconds as they pass, when the loop was set.
    @ObservationIgnored private var held: (deck: Int, since: Date, remaining: TimeInterval)?

    /// Reorder the queue by tempo, key and energy when automix starts.
    var plansOrder = savedFlag(orderKey) {
        didSet { UserDefaults.standard.set(plansOrder, forKey: orderKey) }
    }
    /// The transition planned for the tracks now on the decks.
    private(set) var plan: MixPlan?
    /// Energy of each track of the set in playing order, 0…1; negative where
    /// it is not known. Empty while automix is off.
    private(set) var setEnergies: [Double] = []
    /// Position in the set of the track that is playing.
    var setPosition: Int {
        max((automix.isIncomingReady ? automix.nextIndex - 2 : automix.nextIndex - 1), 0)
    }

    /// The longest each track sounds, in seconds, when the set asks for
    /// short plays. Applies until automix stops.
    private(set) var playLimit: TimeInterval?
    /// Where in its track each deck has to be gone by, under `playLimit`.
    @ObservationIgnored private var leaveBy: [Int: TimeInterval] = [:]

    /// The mix being carried out, and between which decks.
    @ObservationIgnored private var activeMix: (plan: MixPlan, from: Int, to: Int)?
    /// The pair of tracks `plan` was made for.
    @ObservationIgnored private var plannedPair: [UUID?] = []
    /// After a mix, the new track eases back to its own tempo.
    @ObservationIgnored private var returnsTempo = false
    /// Short enough for a cut to land on the beat.
    private static let interval = 0.025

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
    /// `keepsOrder`: the list is already in the order it should play in.
    /// `playLimit`: the longest each track may sound, in seconds.
    func start(with tracks: [Track], keepsOrder: Bool = false, playLimit: TimeInterval? = nil) {
        guard let mixer else { return }
        self.playLimit = playLimit.map { max($0, 20) }
        leaveBy = [:]
        // A track that is already playing gets its time from now.
        for deck in mixer.decks where deck.isPlaying { markStart(of: deck) }
        // What is already on the decks does not need to play again right away.
        let onDecks = Set(library?.deckTrackIDs.values.map { $0 } ?? [])
        let isPlaying = mixer.decks.contains(where: \.isPlaying)
        var queue = tracks.map(\.id).filter { !onDecks.contains($0) || !isPlaying }
        if keepsOrder {
            // A night that was planned plays as planned.
        } else if plansOrder {
            queue = plannedOrder(of: tracks.filter { queue.contains($0.id) }, mixer: mixer)
        } else if shuffles {
            queue.shuffle()
        }
        setEnergies = queue.map { id in
            tracks.first(where: { $0.id == id }).flatMap { library?.energy(of: $0) } ?? -1
        }
        perform(automix.start(queue: queue, decks: deckStates(mixer)))
        if !automix.isRunning { setEnergies = [] }
        guard automix.isRunning, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        automix.stop()
        timer?.invalidate()
        timer = nil
        // Leave the mixer as a person would expect to find it.
        if let mix = activeMix, let mixer { restoreControls(after: mix, mixer: mixer) }
        activeMix = nil
        plan = nil
        plannedPair = []
        returnsTempo = false
        setEnergies = []
        recentStyles = []
        mixer?.sampler.stopTransitions()
        playLimit = nil
        leaveBy = [:]
    }

    /// Notes when a deck that has just started must be gone by.
    private func markStart(of deck: Deck) {
        guard let playLimit else { return }
        leaveBy[deck.index] = deck.livePosition() + playLimit * Double(max(deck.tempoRatio, 0.1))
    }

    /// Where the deck's track ends for automix: its end, or sooner.
    private func end(of deck: Deck) -> TimeInterval {
        min(deck.duration, leaveBy[deck.index] ?? deck.duration)
    }

    /// The queue in the order a DJ would play it, following on from whatever
    /// is playing now.
    private func plannedOrder(of tracks: [Track], mixer: MixerEngine) -> [UUID] {
        func candidate(_ track: Track) -> SetCandidate {
            SetCandidate(
                id: track.id, bpm: track.analysis?.bpm, key: track.analysis?.key,
                energy: library?.energy(of: track)
            )
        }
        let playing = mixer.decks.first(where: \.isPlaying)
            .flatMap { library?.deckTrackIDs[$0.index] }
            .flatMap { library?.library.track($0) }
        return SetPlanner.order(tracks.map(candidate), after: playing.map(candidate))
    }

    func skip() {
        automix.skip()
    }

    private func tick() {
        guard let mixer else { return }
        updatePlan(mixer)
        perform(automix.tick(decks: deckStates(mixer)))
        returnTempo(mixer)
        if !automix.isRunning { stop() }
    }

    // MARK: - DJ mode

    /// Plans the next transition once both tracks are on the decks, and keeps
    /// automix told when it should start.
    private func updatePlan(_ mixer: MixerEngine) {
        guard mixesLikeDJ, case .playing(let index) = automix.phase, automix.isIncomingReady else {
            if activeMix == nil {
                automix.plannedMix = nil
                if plan != nil { plan = nil }
                plannedPair = []
            }
            return
        }
        let outgoing = mixer.decks[index]
        let incoming = mixer.decks[1 - index]
        guard outgoing.hasTrack, incoming.hasTrack else { return }

        let pair = [library?.deckTrackIDs[index], library?.deckTrackIDs[1 - index]]
        if plan == nil || plannedPair != pair {
            let from = Self.side(outgoing, usesCue: false)
            let to = Self.side(incoming, usesCue: true)
            // A DJ's own style is followed as it is; otherwise the director
            // picks the technique.
            let style = usesRepertoire && taste == nil
                ? MixDirector.choose(outgoing: from, incoming: to, recent: recentStyles) : nil
            plan = TransitionPlanner.plan(
                outgoing: from, incoming: to,
                fadeSeconds: min(automix.settings.transitionSeconds, 12), taste: taste,
                leaveBy: leaveBy[index].flatMap { $0 < outgoing.duration ? $0 : nil },
                longestBeats: longestBlend(on: outgoing), style: style
            )
            plannedPair = pair
        }
        guard let plan else { return }
        // In seconds as they pass now, at the outgoing deck's speed.
        let speed = max(Double(outgoing.tempoRatio), 0.1)
        automix.plannedMix = Automix.PlannedMix(
            startRemaining: max(end(of: outgoing) - plan.startTime, 0) / speed,
            length: plan.lengthSeconds / speed, holds: plan.loopBeats > 0
        )
    }

    /// With short plays, the blend takes a quarter of each track's time at most.
    private func longestBlend(on deck: Deck) -> Int {
        guard let playLimit, let beat = deck.analysis?.beatInterval, beat > 0 else {
            return TransitionPlanner.longestBlendBeats
        }
        return min(Int(playLimit / 4 / beat), TransitionPlanner.longestBlendBeats)
    }

    private static func side(_ deck: Deck, usesCue: Bool) -> MixSide {
        var structure: TrackStructure?
        if let waveform = deck.waveform, let analysis = deck.analysis {
            structure = TrackStructure.analyse(waveform: waveform, analysis: analysis, duration: deck.duration)
        }
        return MixSide(
            duration: deck.duration, bpm: deck.analysis?.bpm, key: deck.analysis?.key,
            structure: structure, hasStems: deck.hasStems, cuePoint: usesCue ? deck.cuePoint : nil
        )
    }

    /// Starts the incoming deck the way the plan says. Returns false if there
    /// is no planned mix to start.
    private func startPlannedMix(on index: Int, mixer: MixerEngine) -> Bool {
        guard mixesLikeDJ, var plan, case .mixing(let from, let to) = automix.phase, to == index else {
            return false
        }
        let outgoing = mixer.decks[from]
        let incoming = mixer.decks[to]
        // Started early (a skip) or with the old track already over: there is
        // no phrase to blend on, so fade.
        if !outgoing.isPlaying || outgoing.livePosition() < plan.startTime - 1 {
            plan.style = .filterFade
            plan.loopBeats = 0
            plan.matchesTempo = plan.matchesTempo && outgoing.isPlaying
        }

        incoming.seek(to: min(plan.incomingStart, max(incoming.duration - 1, 0)))
        if plan.matchesTempo, incoming.canSync(to: outgoing) {
            // Key lock keeps the track in its key at the new tempo.
            incoming.setKeyLock(true)
            incoming.sync(to: outgoing)
        }
        let mix = (plan: plan, from: from, to: to)
        activeMix = mix
        self.plan = plan
        recentStyles.append(plan.style)
        soundsPlayed = 0
        hold(outgoing, for: plan)
        apply(TransitionPlanner.controls(style: plan.style, progress: 0, taste: taste), to: mix, mixer: mixer)
        if !incoming.isPlaying { incoming.togglePlay() }
        markStart(of: incoming)
        switch plan.style {
        case .stemSwap: mixer.announce(String(localized: "Mezclando por capas."))
        case .bassSwap: mixer.announce(String(localized: "Mezclando. Cambio de graves."))
        case .filterFade: mixer.announce(String(localized: "Mezclando. Fundido."))
        case .filterSweep: mixer.announce(String(localized: "Mezclando. Barrido de filtro."))
        case .echoOut: mixer.announce(String(localized: "Mezclando. Eco y corte."))
        case .rollDrop: mixer.announce(String(localized: "Mezclando. Redoble y entrada."))
        case .loopBlend: mixer.announce(String(localized: "Mezclando sobre un loop."))
        case .vocalOver: mixer.announce(String(localized: "Mezclando. Voz sobre la base nueva."))
        }
        return true
    }

    private func apply(_ controls: MixControls, to mix: (plan: MixPlan, from: Int, to: Int), mixer: MixerEngine) {
        let outgoing = mixer.decks[mix.from]
        let incoming = mixer.decks[mix.to]
        let fromSide: Float = mix.from == 0 ? -1 : 1
        mixer.setCrossfader(fromSide - 2 * fromSide * Float(controls.crossfade))

        // Measured from where the bands rest: the centre, or the
        // equalisation kept for every song.
        let outgoingLow = mixer.eqPosition(.low, moved: controls.outgoingLow)
        let outgoingMid = mixer.eqPosition(.mid, moved: controls.outgoingMid)
        let outgoingHigh = mixer.eqPosition(.high, moved: controls.outgoingHigh)
        let incomingLow = mixer.eqPosition(.low, moved: controls.incomingLow)
        if outgoing.eq(.low) != outgoingLow { outgoing.setEQ(.low, outgoingLow) }
        if outgoing.eq(.high) != outgoingHigh { outgoing.setEQ(.high, outgoingHigh) }
        if incoming.eq(.low) != incomingLow { incoming.setEQ(.low, incomingLow) }
        if outgoing.eq(.mid) != outgoingMid { outgoing.setEQ(.mid, outgoingMid) }
        if outgoing.filterKnob != controls.outgoingFilter { outgoing.setFilterKnob(controls.outgoingFilter) }
        if incoming.filterKnob != controls.incomingFilter { incoming.setFilterKnob(controls.incomingFilter) }

        if let echo = controls.outgoingEcho {
            if effectBefore == nil {
                effectBefore = (outgoing.effect, outgoing.effectEnabled, outgoing.effectAmount, outgoing.effectBeats)
                outgoing.setEffect(.echo)
                outgoing.setEffectBeats(0.5)
                outgoing.setEffectAmount(echo)
                outgoing.setEffectEnabled(true)
            } else if outgoing.effectAmount != echo {
                outgoing.setEffectAmount(echo)
            }
        }
        if let roll = controls.outgoingRoll {
            if loopBeatsBefore == nil {
                loopBeatsBefore = outgoing.loopBeats
                outgoing.beginLoopRoll(beats: roll)
                outgoing.setLoopBeats(roll)
            } else if outgoing.loopBeats != roll {
                outgoing.setLoopBeats(roll)
            }
        } else {
            endRoll(on: outgoing)
        }
        if mix.plan.style == .stemSwap || mix.plan.style == .vocalOver {
            if outgoing.drumsLevel != controls.outgoingDrums { outgoing.setDrumsLevel(controls.outgoingDrums) }
            if outgoing.bassLevel != controls.outgoingBass { outgoing.setBassLevel(controls.outgoingBass) }
            if outgoing.vocalsLevel != controls.outgoingVocals { outgoing.setVocalsLevel(controls.outgoingVocals) }
            if outgoing.otherLevel != controls.outgoingOther { outgoing.setOtherLevel(controls.outgoingOther) }
            if incoming.bassLevel != controls.incomingBass { incoming.setBassLevel(controls.incomingBass) }
            if incoming.vocalsLevel != controls.incomingVocals { incoming.setVocalsLevel(controls.incomingVocals) }
            if incoming.otherLevel != controls.incomingOther { incoming.setOtherLevel(controls.incomingOther) }
        }
    }

    /// Ends the roll a mix started, and gives the deck back its loop size.
    private func endRoll(on deck: Deck) {
        guard let before = loopBeatsBefore else { return }
        loopBeatsBefore = nil
        deck.endLoopRoll()
        deck.setLoopBeats(before)
    }

    /// Plays the sounds of the mix that are due.
    private func playSounds(of mix: (plan: MixPlan, from: Int, to: Int), progress: Double, mixer: MixerEngine) {
        guard playsSounds else { return }
        let sounds = TransitionPlanner.sounds(for: mix.plan)
        let speed = Double(max(mixer.decks[mix.from].tempoRatio, 0.1))
        while soundsPlayed < sounds.count, progress >= sounds[soundsPlayed].start - 1e-6 {
            let sound = sounds[soundsPlayed]
            let kind: Sampler.TransitionSound
            switch sound.kind {
            case .riser: kind = .riser
            case .impact: kind = .impact
            case .downlifter: kind = .downlifter
            case .swell: kind = .swell
            }
            // One after another on two voices, so a boom does not cut a rise short.
            mixer.sampler.playTransition(kind, seconds: sound.seconds / speed, voice: soundsPlayed % 2)
            soundsPlayed += 1
        }
    }

    /// Sets the loop that holds the outgoing track for the mix, if the plan
    /// asks for one and the track has not passed it yet.
    private func hold(_ deck: Deck, for plan: MixPlan) {
        guard plan.loopBeats > 0, let beat = deck.analysis?.beatInterval, beat > 0 else { return }
        let loopEnd = plan.startTime + Double(plan.loopBeats) * beat
        let position = deck.livePosition()
        guard position < loopEnd - 0.05 else { return }
        deck.restoreLoop(from: plan.startTime, to: loopEnd)
        let left = max(end(of: deck) - position, 0) / Double(max(deck.tempoRatio, 0.1))
        held = (deck.index, Date(), left)
    }

    /// Puts back everything a mix moved, on both decks.
    private func restoreControls(after mix: (plan: MixPlan, from: Int, to: Int), mixer: MixerEngine) {
        let outgoing = mixer.decks[mix.from]
        endRoll(on: outgoing)
        if held != nil {
            held = nil
            outgoing.exitLoop()
        }
        if let before = effectBefore {
            effectBefore = nil
            outgoing.setEffectEnabled(before.isOn)
            outgoing.setEffect(before.effect)
            outgoing.setEffectAmount(before.amount)
            outgoing.setEffectBeats(before.beats)
        }
        for index in [mix.from, mix.to] {
            let deck = mixer.decks[index]
            deck.setEQ(.low, mixer.restingEQ(.low))
            deck.setEQ(.mid, mixer.restingEQ(.mid))
            deck.setEQ(.high, mixer.restingEQ(.high))
            deck.setFilterKnob(0)
            if mix.plan.style == .stemSwap || mix.plan.style == .vocalOver { deck.resetStems() }
        }
    }

    /// Eases the playing track back to its own tempo after a mix, so the set
    /// does not stay at the speed of its first track.
    private func returnTempo(_ mixer: MixerEngine) {
        guard returnsTempo, case .playing(let index) = automix.phase else { return }
        let deck = mixer.decks[index]
        guard deck.isPlaying, deck.tempoSlider != 0 else {
            returnsTempo = false
            return
        }
        // 0.15 % of tempo a second: too slow to notice.
        let step = Float(0.0015 * Self.interval) / deck.tempoRange.rawValue
        let slider = deck.tempoSlider
        deck.setTempoSlider(abs(slider) <= step ? 0 : slider - (slider > 0 ? step : -step))
    }

    private func deckStates(_ mixer: MixerEngine) -> [AutomixDeckState] {
        mixer.decks.map { deck in
            // While a roll repeats, the track carries on underneath.
            if let held, held.deck == deck.index {
                // A track held in a loop goes nowhere: the mix runs by the clock,
                // past what was left of the track if need be.
                return AutomixDeckState(
                    isPlaying: deck.isPlaying, remaining: held.remaining - Date().timeIntervalSince(held.since)
                )
            }
            let position = deck.liveSlipPosition() ?? deck.livePosition()
            let left = max(end(of: deck) - position, 0) / Double(max(deck.tempoRatio, 0.1))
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
                if startPlannedMix(on: index, mixer: mixer) { continue }
                let deck = mixer.decks[index]
                // Start from the track's cue point if it has one.
                if deck.cuePoint > 0, deck.position == 0 { deck.seek(to: deck.cuePoint) }
                if let matching { deck.sync(to: mixer.decks[matching]) }
                if !deck.isPlaying { deck.togglePlay() }
                markStart(of: deck)

            case .pause(let index):
                let deck = mixer.decks[index]
                if deck.isPlaying { deck.togglePlay() }
                leaveBy[index] = nil
                if let mix = activeMix, mix.from == index {
                    // The mix is over.
                    restoreControls(after: mix, mixer: mixer)
                    activeMix = nil
                    plan = nil
                    plannedPair = []
                    returnsTempo = mix.plan.matchesTempo
                }

            case .crossfader(let position):
                if let mix = activeMix {
                    // Automix reports how far the mix is as a crossfader
                    // position; the plan decides what the mixer does with it.
                    let fromSide: Float = mix.from == 0 ? -1 : 1
                    let progress = Double((position - fromSide) / (-2 * fromSide))
                    playSounds(of: mix, progress: progress, mixer: mixer)
                    apply(
                        TransitionPlanner.controls(style: mix.plan.style, progress: progress, taste: taste),
                        to: mix, mixer: mixer
                    )
                } else {
                    mixer.setCrossfader(position)
                }
            }
        }
    }
}

private let djKey = "automixLikeDJ"
private let orderKey = "automixPlansOrder"
private let meKey = "automixLikeMe"
private let repertoireKey = "automixRepertoire"
private let soundsKey = "automixSounds"

/// A saved on/off setting; on until the user turns it off.
private func savedFlag(_ key: String) -> Bool {
    UserDefaults.standard.object(forKey: key) as? Bool ?? true
}
