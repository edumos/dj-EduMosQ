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
    /// The controller the mapping in use belongs to. Stays after it is
    /// unplugged, so its mapping can still be looked at.
    private(set) var activeDevice: String?
    /// The function waiting for the user to move a control, while learning.
    private(set) var learning: ControlBinding?
    /// Waiting for the user to press the controller's SHIFT button.
    private(set) var isLearningShift = false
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

    /// The mappings the user has changed, by the name of their controller.
    @ObservationIgnored private var ownMappings: [String: ControllerMapping] = [:]
    /// The one mapping earlier versions kept, from when there was only the Hercules.
    @ObservationIgnored private var earlierMapping: ControllerMapping?
    /// The control learned last and when it last sent something: while it
    /// keeps moving it must not take the next function as well.
    @ObservationIgnored private var lastLearned: (id: ControlID, seen: Date)?

    private static let mappingKey = "controllerMapping"
    private static let mappingsKey = "controllerMappings"
    private static let herculesID = "hercules-inpulse-300"

    init() {
        let defaults = UserDefaults.standard
        earlierMapping = defaults.data(forKey: Self.mappingKey)
            .flatMap { try? JSONDecoder().decode(ControllerMapping.self, from: $0) }
        ownMappings = defaults.data(forKey: Self.mappingsKey)
            .flatMap { try? JSONDecoder().decode([String: ControllerMapping].self, from: $0) } ?? [:]
        if let earlierMapping {
            mapping = earlierMapping
            translator.mapping = earlierMapping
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
                self?.chooseDevice()
            }
        }
        isAvailable = connection.start()

        lightTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLights() }
        }
    }

    // MARK: - Mapping

    /// The ready-made mapping for the controller in use, if there is one.
    var preset: ControllerPreset? {
        activeDevice.flatMap(ControllerPreset.preset(forDevice:))
    }

    /// The mapping in use is a ready-made one nobody has tried on the real controller.
    var isUntested: Bool {
        guard let preset = ControllerPreset.preset(named: mapping.name) else { return false }
        return !preset.isTested
    }

    /// Each controller gets its own mapping: the one the user changed for it,
    /// else the ready-made one for its model, else an empty one to fill in.
    private func chooseDevice() {
        let known = deviceNames.first { ownMappings[$0] != nil || ControllerPreset.preset(forDevice: $0) != nil }
        guard let device = known ?? deviceNames.first, device != activeDevice else { return }
        activeDevice = device
        cancelLearning()
        if let own = ownMappings[device] {
            use(own)
        } else if let preset = ControllerPreset.preset(forDevice: device) {
            use(preset.id == Self.herculesID ? earlierMapping ?? preset.mapping : preset.mapping)
        } else {
            use(ControllerMapping(name: device))
        }
    }

    private func use(_ new: ControllerMapping) {
        mapping = new
        translator.mapping = new
        lightStates.removeAll()
        tempoTakeover.removeAll()
    }

    private func setMapping(_ new: ControllerMapping) {
        use(new)
        let defaults = UserDefaults.standard
        if let activeDevice {
            ownMappings[activeDevice] = new
            if let data = try? JSONEncoder().encode(ownMappings) {
                defaults.set(data, forKey: Self.mappingsKey)
            }
        } else if let data = try? JSONEncoder().encode(new) {
            earlierMapping = new
            defaults.set(data, forKey: Self.mappingKey)
        }
    }

    /// On while the settings screen is open, so the monitor costs nothing
    /// during a set.
    var isMonitoring = false {
        didSet { if !isMonitoring { lastInput = nil } }
    }

    func beginLearning(_ binding: ControlBinding) {
        isLearningShift = false
        learning = binding
    }

    func beginLearningShift() {
        learning = nil
        isLearningShift = true
    }

    func cancelLearning() {
        learning = nil
        isLearningShift = false
    }

    func clear(_ binding: ControlBinding) {
        var changed = mapping
        changed.unbind(binding)
        setMapping(changed)
    }

    func invert(_ binding: ControlBinding) {
        var changed = mapping
        changed.invert(binding)
        setMapping(changed)
    }

    /// How much track one step of the wheel moves while scratching.
    func setJogSecondsPerStep(_ seconds: Double) {
        var changed = mapping
        changed.jogSecondsPerStep = min(max(seconds, 0.001), 0.03)
        setMapping(changed)
    }

    /// Back to the ready-made mapping of the controller, or to nothing
    /// assigned when there is none for it.
    func restorePreset() {
        cancelLearning()
        setMapping(preset?.mapping ?? ControllerMapping(name: activeDevice ?? mapping.name))
    }

    func use(_ preset: ControllerPreset) {
        cancelLearning()
        setMapping(preset.mapping)
    }

    /// Starts over with nothing assigned, to map a controller by hand.
    func clearMapping() {
        cancelLearning()
        setMapping(ControllerMapping(name: activeDevice ?? String(localized: "Mapeo propio")))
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
            if learning != nil || isLearningShift || lastLearned != nil, learn(from: message) { continue }
            if let event = translator.translate(message) { handle(event) }
        }
    }

    /// Takes a message for the function being learned. Returns whether the
    /// message was used up and must not act on the mixer.
    private func learn(from message: MIDIMessage) -> Bool {
        let id = ControlID(message)
        let now = Date()

        // The control learned a moment ago is still moving, or its other half is arriving.
        if let last = lastLearned {
            if now.timeIntervalSince(last.seen) > 0.8 {
                lastLearned = nil
            } else if id == last.id || mapping.fineControls[id] == last.id {
                lastLearned?.seen = now
                return learning != nil
            } else if message.kind == .controlChange {
                var changed = mapping
                if changed.pairHalves(last.id, with: id) {
                    setMapping(changed)
                    // The coarse half is the control from now on.
                    lastLearned = (changed.fineControls[id] ?? last.id, now)
                    return learning != nil
                }
            }
        }

        if isLearningShift {
            guard message.isPress else { return true }
            var changed = mapping
            changed.setShift(id)
            setMapping(changed)
            isLearningShift = false
            return true
        }
        guard let binding = learning else { return false }

        // SHIFT keeps working while learning: what is learned with it held
        // goes to the SHIFT layer.
        if mapping.shiftControls.contains(id) {
            _ = translator.translate(message)
            return true
        }
        // Learn from a press or a movement, not from a button's release, and
        // only from the kind of control the function needs: touching the
        // wheel must not be taken for turning it.
        switch binding.function.kind {
        case .button:
            guard message.isPress || (message.kind == .controlChange && message.value > 0) else { return true }
        case .absolute:
            guard message.kind == .controlChange || message.kind == .pitchBend else { return true }
        case .relative:
            guard message.kind == .controlChange else { return true }
        }
        // A wheel that sends the same whether or not it is touched already
        // nudges when turned without touching: nothing more to assign.
        if binding.function == .jogBend,
           mapping.bindings[id] == ControlBinding(.jogScratch, deck: binding.deck) {
            learning = nil
            lastLearned = (id, now)
            return true
        }

        var changed = mapping
        changed.learn(from: message, for: binding, shifted: translator.isShiftHeld)
        setMapping(changed)
        learning = nil
        lastLearned = (id, now)
        return true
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
            case .eqLow: if let deck { mixer.setEQ(.low, centred, on: deck) }
            case .eqMid: if let deck { mixer.setEQ(.mid, centred, on: deck) }
            case .eqHigh: if let deck { mixer.setEQ(.high, centred, on: deck) }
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
