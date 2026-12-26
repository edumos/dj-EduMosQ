import AudioEngine
import Controllers
import Foundation
import MusicLibrary
import Observation

/// Connects MIDI controllers to the mixer: turns what the controls send into
/// actions, keeps the controller's lights in step with the app, and lets the
/// user reassign controls.
@MainActor
@Observable
final class ControllerCoordinator {
    /// Names of the MIDI devices currently attached.
    private(set) var deviceNames: [String] = []
    private(set) var isAvailable = false
    private(set) var mapping = ControllerMapping.herculesInpulse300
    /// The function waiting for the user to move a control, while learning.
    private(set) var learning: ControlBinding?
    /// True for a moment after the browse knob moves, to show what is selected.
    private(set) var showsBrowseSelection = false
    /// The last thing the controller sent and what the app took it for, to
    /// check a control from the settings screen.
    private(set) var lastInput: String?

    @ObservationIgnored private let connection = MIDIConnection()
    @ObservationIgnored private var translator = ControllerTranslator(mapping: .herculesInpulse300)
    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private var lightTimer: Timer?
    @ObservationIgnored private var lightStates: [ControlBinding: Bool] = [:]
    @ObservationIgnored private var browseGeneration = 0
    @ObservationIgnored private var tempoTakeover: [Int: SoftTakeover] = [:]

    private static let mappingKey = "controllerMapping"

    init() {
        let saved = UserDefaults.standard.data(forKey: Self.mappingKey)
            .flatMap { try? JSONDecoder().decode(ControllerMapping.self, from: $0) }
        if let saved {
            mapping = saved
            translator.mapping = saved
        }
    }

    func start(mixer: MixerEngine, library: LibraryModel) {
        guard self.mixer == nil else { return }
        self.mixer = mixer
        self.library = library

        connection.onMessages = { [weak self] messages in
            MainActor.assumeIsolated { self?.receive(messages) }
        }
        connection.onSourcesChanged = { [weak self] names in
            MainActor.assumeIsolated {
                self?.deviceNames = names
                self?.lightStates.removeAll() // a newly attached controller needs every light sent
            }
        }
        isAvailable = connection.start()

        lightTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLights() }
        }
    }

    // MARK: - Mapping

    private func setMapping(_ new: ControllerMapping) {
        mapping = new
        translator.mapping = new
        lightStates.removeAll()
        if let data = try? JSONEncoder().encode(new) {
            UserDefaults.standard.set(data, forKey: Self.mappingKey)
        }
    }

    /// On while the settings screen is open, so the monitor costs nothing
    /// during a set.
    var isMonitoring = false {
        didSet { if !isMonitoring { lastInput = nil } }
    }

    func beginLearning(_ binding: ControlBinding) {
        learning = binding
    }

    func cancelLearning() {
        learning = nil
    }

    func clear(_ binding: ControlBinding) {
        var changed = mapping
        changed.unbind(binding)
        setMapping(changed)
    }

    func restorePreset() {
        learning = nil
        setMapping(.herculesInpulse300)
    }

    // MARK: - Input

    private func receive(_ messages: [MIDIMessage]) {
        for message in messages {
            if isMonitoring {
                let id = ControlID(message)
                let function = mapping.bindings[id].map { binding in
                    binding.deck.map { "\(binding.function.rawValue), deck \($0 == 0 ? "A" : "B")" } // names of functions as the mapping stores them
                        ?? binding.function.rawValue
                }
                let value = String(message.value)
                let action = function ?? String(localized: "sin asignar")
                lastInput = String(localized: "\(id.label), valor \(value) → \(action)")
            }
            if let binding = learning {
                // Learn from a press or a movement, not from a button's release.
                guard message.kind == .controlChange || message.isPress else { continue }
                var changed = mapping
                changed.learn(ControlID(message), for: binding)
                setMapping(changed)
                learning = nil
                continue
            }
            if let event = translator.translate(message) { handle(event) }
        }
    }

    private func handle(_ event: ControlEvent) {
        guard let mixer else { return }
        let binding = event.binding
        let deck = binding.deck.flatMap { mixer.decks.indices.contains($0) ? mixer.decks[$0] : nil }

        switch event {
        case .button(_, let pressed):
            if let deck {
                handleButton(binding, pressed: pressed, deck: deck, mixer: mixer)
            } else if pressed {
                switch binding.function {
                case .samplerPad: mixer.sampler.trigger(Int(binding.parameter))
                case .samplerStop: mixer.sampler.stop(Int(binding.parameter))
                case .record: mixer.toggleRecording()
                default: break
                }
            }

        case .absolute(_, let value):
            let centred = Float(value * 2 - 1)
            switch binding.function {
            case .crossfader: mixer.setCrossfader(centred)
            case .masterVolume: mixer.setMasterGain(Float(value))
            case .phonesVolume: mixer.setPhonesVolume(Float(value))
            case .cueMix: mixer.setCueMix(Float(value))
            case .volume: deck?.setFaderPosition(Float(value))
            case .trim: deck?.setTrimKnob(centred)
            case .eqLow: deck?.setEQ(.low, centred)
            case .eqMid: deck?.setEQ(.mid, centred)
            case .eqHigh: deck?.setEQ(.high, centred)
            case .filter: deck?.setFilterKnob(centred)
            case .tempo:
                // After SYNC the fader has to move clearly to take the tempo back.
                if let deck, tempoTakeover[deck.index, default: SoftTakeover()]
                    .accepts(hardware: centred, current: deck.tempoSlider) {
                    deck.setTempoSlider(centred)
                }
            case .effectAmount: deck?.setEffectAmount(Float(value))
            default: break
            }

        case .relative(_, let steps):
            switch binding.function {
            case .browse:
                library?.browse(by: steps)
                flashBrowseSelection()
            case .jogScratch:
                // Turned while the top is touched; without the touch it only nudges.
                if let deck, deck.isScratching {
                    deck.scratch(by: Double(steps) * mapping.jogSecondsPerStep)
                } else {
                    deck?.bend(steps: steps)
                }
            case .jogBend:
                deck?.bend(steps: steps)
            default: break
            }
        }
    }

    private func handleButton(_ binding: ControlBinding, pressed: Bool, deck: Deck, mixer: MixerEngine) {
        let pad = Int(binding.parameter)
        // Buttons that act while held.
        switch binding.function {
        case .cue:
            if pressed { deck.cuePressed() } else { deck.cueReleased() }
            return
        case .jogTouch:
            if pressed { deck.beginScratch() } else { deck.endScratch() }
            return
        case .loopRoll:
            if pressed { deck.beginLoopRoll(beats: binding.parameter) } else { deck.endLoopRoll() }
            return
        default:
            break
        }

        guard pressed else { return }
        switch binding.function {
        case .play: deck.togglePlay()
        case .sync:
            if let other = mixer.decks.first(where: { $0 !== deck }) { deck.sync(to: other) }
        case .headphoneCue: deck.setCueEnabled(!deck.cueEnabled)
        case .load:
            // One load at a time, and never over a deck the audience is hearing:
            // a second press while the first is still decoding only piles up work.
            guard !deck.isLoading, !deck.isPlaying else { break }
            if let track = library?.browseTrack, let library {
                Task { await library.load(track, into: deck) }
            } else {
                // Nothing chosen with the browse knob yet: pick the first track and show it.
                library?.browse(by: 1)
                flashBrowseSelection()
            }
        case .slip: deck.setSlip(!deck.slipEnabled)
        case .quantize: deck.setQuantize(!deck.quantizeEnabled)
        case .keyLock: deck.setKeyLock(!deck.keyLockEnabled)
        case .loopIn: deck.loopIn()
        case .loopOut: deck.loopOut()
        case .loopToggle: deck.toggleLoop()
        case .loopHalve: deck.halveLoop()
        case .loopDouble: deck.doubleLoop()
        case .beatJumpBack: deck.beatJump(direction: -1, beats: binding.parameter > 0 ? binding.parameter : nil)
        case .beatJumpForward: deck.beatJump(direction: 1, beats: binding.parameter > 0 ? binding.parameter : nil)
        case .effectToggle: deck.setEffectEnabled(!deck.effectEnabled)
        case .hotCue: deck.hotCuePressed(pad)
        case .clearHotCue: deck.clearHotCue(pad)
        default: break
        }
    }

    private func flashBrowseSelection() {
        browseGeneration += 1
        let generation = browseGeneration
        showsBrowseSelection = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.browseGeneration == generation else { return }
            self.showsBrowseSelection = false
        }
    }

    // MARK: - Lights

    /// Sends a light only when its state changed since the last pass.
    private func refreshLights() {
        guard let mixer, !deviceNames.isEmpty else { return }
        var messages: [MIDIMessage] = []
        for binding in mapping.lights.keys {
            let on = isLit(binding, mixer: mixer)
            guard lightStates[binding] != on, let message = mapping.lightMessage(for: binding, on: on) else { continue }
            lightStates[binding] = on
            messages.append(message)
        }
        connection.send(messages)
    }

    private func isLit(_ binding: ControlBinding, mixer: MixerEngine) -> Bool {
        let pad = Int(binding.parameter)
        if binding.function == .samplerPad {
            return mixer.sampler.pads.indices.contains(pad) && mixer.sampler.pads[pad].isPlaying
        }
        if binding.function == .record { return mixer.recorder.isRecording }
        guard let index = binding.deck, mixer.decks.indices.contains(index) else { return false }
        let deck = mixer.decks[index]
        switch binding.function {
        case .play: return deck.isPlaying
        case .cue: return deck.hasTrack && !deck.isPlaying
        case .headphoneCue: return deck.cueEnabled
        case .slip: return deck.slipEnabled
        case .quantize: return deck.quantizeEnabled
        case .keyLock: return deck.keyLockEnabled
        case .sync:
            // Lit while this deck runs at the other's tempo (or half or double).
            guard let own = deck.bpm, let other = mixer.decks.first(where: { $0 !== deck })?.bpm, other > 0
            else { return false }
            let ratio = own / other
            return [0.5, 1, 2].contains { abs(ratio - $0) < 0.002 }
        case .loopIn, .loopToggle: return deck.isLooping || deck.loopInPoint != nil
        case .effectToggle: return deck.effectEnabled
        case .hotCue: return deck.hotCues.indices.contains(pad) && deck.hotCues[pad] != nil
        default: return false
        }
    }
}
