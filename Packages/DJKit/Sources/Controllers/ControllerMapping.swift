import Foundation

/// What a control can do in the app.
public enum ControlFunction: String, Codable, CaseIterable, Sendable {
    // Buttons, per deck
    case play, cue, sync, headphoneCue, load, slip, quantize, keyLock
    case loopIn, loopOut, loopToggle, loopHalve, loopDouble
    case beatJumpBack, beatJumpForward, effectToggle, jogTouch
    // Pads, per deck; `Binding.parameter` says which one
    case hotCue, clearHotCue, loopRoll
    // Knobs and faders, per deck
    case volume, trim, eqLow, eqMid, eqHigh, filter, tempo, effectAmount
    // Jog wheel, per deck
    case jogScratch, jogBend
    // Whole mixer
    case crossfader, masterVolume, phonesVolume, cueMix, browse, samplerPad, samplerStop, record

    public enum Kind: Sendable {
        /// Pressed and released.
        case button
        /// A position from one end to the other.
        case absolute
        /// Turns without end, reporting steps in either direction.
        case relative
    }

    public var kind: Kind {
        switch self {
        case .volume, .trim, .eqLow, .eqMid, .eqHigh, .filter, .tempo, .effectAmount,
             .crossfader, .masterVolume, .phonesVolume, .cueMix:
            return .absolute
        case .jogScratch, .jogBend, .browse:
            return .relative
        default:
            return .button
        }
    }

    public var isPerDeck: Bool {
        switch self {
        case .crossfader, .masterVolume, .phonesVolume, .cueMix, .browse, .samplerPad, .samplerStop, .record:
            return false
        default:
            return true
        }
    }
}

/// A function on a particular deck, pad or size.
public struct ControlBinding: Hashable, Codable, Sendable {
    public var function: ControlFunction
    /// Deck index, for per-deck functions.
    public var deck: Int?
    /// Pad number from 0 for hot cues and sampler pads; length in beats for
    /// loop rolls and beat jumps (0 = the size chosen on screen).
    public var parameter: Double
    /// For faders mounted the other way round.
    public var inverted: Bool

    public init(_ function: ControlFunction, deck: Int? = nil, parameter: Double = 0, inverted: Bool = false) {
        self.function = function
        self.deck = deck
        self.parameter = parameter
        self.inverted = inverted
    }
}

/// What a control did, ready for the app to act on.
public enum ControlEvent: Equatable, Sendable {
    case button(ControlBinding, pressed: Bool)
    /// 0…1.
    case absolute(ControlBinding, value: Double)
    /// Positive = clockwise.
    case relative(ControlBinding, steps: Int)

    public var binding: ControlBinding {
        switch self {
        case .button(let binding, _), .absolute(let binding, _), .relative(let binding, _): binding
        }
    }
}

/// Which control does what on one model of controller.
public struct ControllerMapping: Codable, Equatable, Sendable {
    public var name: String
    public private(set) var bindings: [ControlID: ControlBinding] = [:]
    /// What the same controls do while a SHIFT button is held, on controllers
    /// that leave SHIFT to the software. Those that handle it themselves send
    /// other messages instead, which sit in `bindings` like any other.
    public private(set) var shiftedBindings: [ControlID: ControlBinding] = [:]
    /// The SHIFT buttons, for controllers that leave SHIFT to the software.
    public private(set) var shiftControls: Set<ControlID> = []
    /// Controllers that carry the fine half of a 14-bit fader, keyed to the
    /// controller that carries the coarse half.
    public private(set) var fineControls: [ControlID: ControlID] = [:]
    /// The largest position of a two-part fader that does not use all 14
    /// bits, keyed by its coarse controller: 1023 for a 10-bit one.
    public private(set) var fullScales: [ControlID: Int] = [:]
    /// Wheels and encoders that count from the middle (65 = one step
    /// clockwise, 63 = one back) instead of in two's complement (1 and 127).
    public private(set) var centredControls: Set<ControlID> = []
    /// Lights: the note to send for the state of a function.
    public private(set) var lights: [ControlBinding: ControlID] = [:]
    /// What to send for a light that is off. Some controllers keep their
    /// buttons faintly lit with 1 so they can be found in the dark.
    public var lightOffValue: UInt8 = 0
    /// How much track one step of the jog wheel moves while scratching, in seconds.
    public var jogSecondsPerStep: Double

    public init(name: String, jogSecondsPerStep: Double = 0.0075) {
        self.name = name
        self.jogSecondsPerStep = jogSecondsPerStep
    }

    /// Mappings saved by earlier versions lack the newer parts.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        bindings = try values.decode([ControlID: ControlBinding].self, forKey: .bindings)
        shiftedBindings = try values.decodeIfPresent([ControlID: ControlBinding].self, forKey: .shiftedBindings) ?? [:]
        shiftControls = try values.decodeIfPresent(Set<ControlID>.self, forKey: .shiftControls) ?? []
        fineControls = try values.decodeIfPresent([ControlID: ControlID].self, forKey: .fineControls) ?? [:]
        fullScales = try values.decodeIfPresent([ControlID: Int].self, forKey: .fullScales) ?? [:]
        centredControls = try values.decodeIfPresent(Set<ControlID>.self, forKey: .centredControls) ?? []
        lights = try values.decodeIfPresent([ControlBinding: ControlID].self, forKey: .lights) ?? [:]
        lightOffValue = try values.decodeIfPresent(UInt8.self, forKey: .lightOffValue) ?? 0
        jogSecondsPerStep = try values.decodeIfPresent(Double.self, forKey: .jogSecondsPerStep) ?? 0.0075
    }

    public var isEmpty: Bool { bindings.isEmpty && shiftedBindings.isEmpty }

    /// Assigns a control. Several controls may share a function.
    public mutating func bind(
        _ id: ControlID, to binding: ControlBinding, fine: ControlID? = nil, fullScale: Int? = nil,
        centred: Bool = false, shifted: Bool = false
    ) {
        if shifted {
            shiftedBindings[id] = binding
        } else {
            bindings[id] = binding
            fineControls = fineControls.filter { $0.value != id && $0.key != id }
            if let fine { fineControls[fine] = id }
            fullScales[id] = fine == nil ? nil : fullScale
        }
        if centred { centredControls.insert(id) } else if !shifted { centredControls.remove(id) }
    }

    /// Marks a button as SHIFT: while it is held, `shiftedBindings` apply.
    public mutating func setShift(_ id: ControlID) {
        shiftControls.insert(id)
        bindings[id] = nil
    }

    /// Assigns a control chosen by the user: it replaces whatever did
    /// `binding` before, so a function ends up on exactly that control.
    public mutating func learn(_ id: ControlID, for binding: ControlBinding, centred: Bool = false, shifted: Bool = false) {
        unbind(binding)
        shiftControls.remove(id)
        bind(id, to: binding, centred: centred, shifted: shifted)
    }

    /// Learns from the message a control sent when the user moved it. For a
    /// wheel or encoder, the value tells which way of counting it uses: a
    /// slow turn sends 1 or 127 in two's complement, 65 or 63 from the middle.
    public mutating func learn(from message: MIDIMessage, for binding: ControlBinding, shifted: Bool = false) {
        let centred = binding.function.kind == .relative && message.kind == .controlChange
            && (33...95).contains(message.value)
        learn(ControlID(message), for: binding, centred: centred, shifted: shifted)
    }

    /// After learning a fader on `learned`, another controller arriving with
    /// it may be the other half of a 14-bit position: by convention the fine
    /// half is 32 above the coarse one, on the same channel. Returns whether
    /// the two were paired.
    @discardableResult
    public mutating func pairHalves(_ learned: ControlID, with other: ControlID) -> Bool {
        guard !learned.isNote, !other.isNote, !learned.isBend, !other.isBend,
              learned.channel == other.channel, let binding = bindings[learned],
              binding.function.kind == .absolute
        else { return false }
        if learned.number < 32, other.number == learned.number + 32, bindings[other] == nil {
            bind(learned, to: binding, fine: other)
            return true
        }
        if (32..<64).contains(learned.number), other.number == learned.number - 32, bindings[other] == nil {
            // The fine half got there first: the real control is the other one.
            bindings[learned] = nil
            bind(other, to: binding, fine: learned)
            return true
        }
        return false
    }

    /// Turns a fader the other way round, for those mounted upside down.
    public mutating func invert(_ binding: ControlBinding) {
        for (id, existing) in bindings where existing == binding {
            bindings[id]?.inverted.toggle()
        }
    }

    public mutating func unbind(_ binding: ControlBinding) {
        for (id, existing) in bindings where existing.sameFunction(as: binding) {
            bindings[id] = nil
            fineControls = fineControls.filter { $0.value != id }
            fullScales[id] = nil
            centredControls.remove(id)
        }
        for (id, existing) in shiftedBindings where existing.sameFunction(as: binding) {
            shiftedBindings[id] = nil
        }
    }

    public mutating func setLight(_ id: ControlID, for binding: ControlBinding) {
        lights[binding] = id
    }

    /// The control that does `binding`, and whether SHIFT must be held.
    public func control(for binding: ControlBinding) -> ControlID? {
        bindings.first { $0.value.sameFunction(as: binding) }?.key
            ?? shiftedBindings.first { $0.value.sameFunction(as: binding) }?.key
    }

    public func needsShift(for binding: ControlBinding) -> Bool {
        !bindings.contains { $0.value.sameFunction(as: binding) }
            && shiftedBindings.contains { $0.value.sameFunction(as: binding) }
    }

    public func isInverted(_ binding: ControlBinding) -> Bool {
        bindings.first { $0.value.sameFunction(as: binding) }?.value.inverted ?? false
    }

    /// The message that switches the light of `binding` on or off, if it has one.
    public func lightMessage(for binding: ControlBinding, on: Bool) -> MIDIMessage? {
        guard let id = lights[binding] else { return nil }
        return MIDIMessage(kind: .noteOn, channel: id.channel, number: id.number, value: on ? 0x7F : lightOffValue)
    }
}

extension ControlBinding {
    /// The same function on the same deck and pad, whichever way the fader faces.
    func sameFunction(as other: ControlBinding) -> Bool {
        function == other.function && deck == other.deck && parameter == other.parameter
    }
}

/// Turns incoming messages into events using a mapping. Keeps the state that
/// 14-bit faders and SHIFT buttons need between messages.
public struct ControllerTranslator: Sendable {
    public var mapping: ControllerMapping {
        didSet { heldShifts.formIntersection(mapping.shiftControls) }
    }
    private var coarse: [ControlID: UInt8] = [:]
    private var fine: [ControlID: UInt8] = [:]
    private var heldShifts: Set<ControlID> = []

    public init(mapping: ControllerMapping) {
        self.mapping = mapping
    }

    /// A SHIFT button of the mapping is down.
    public var isShiftHeld: Bool { !heldShifts.isEmpty }

    public mutating func translate(_ message: MIDIMessage) -> ControlEvent? {
        let id = ControlID(message)

        if id.isNote, mapping.shiftControls.contains(id) {
            if message.isPress { heldShifts.insert(id) } else { heldShifts.remove(id) }
            return nil
        }

        if message.kind == .pitchBend {
            guard let binding = mapping.bindings[id], binding.function.kind == .absolute else { return nil }
            return .absolute(binding, value: Self.position(high: message.value, low: message.number, binding))
        }

        // Fine half of a 14-bit control: remember it, and refine the last
        // coarse position if there is one.
        if !id.isNote, let coarseID = mapping.fineControls[id] {
            fine[coarseID] = message.value
            guard let binding = mapping.bindings[coarseID], let high = coarse[coarseID] else { return nil }
            return .absolute(binding, value: position(of: coarseID, high: high, low: message.value, binding))
        }

        let shifted = isShiftHeld ? mapping.shiftedBindings[id] : nil
        // A button let go after SHIFT was: its release still belongs to what it started.
        let released = id.isNote && !message.isPress ? mapping.shiftedBindings[id] : nil
        guard let binding = shifted ?? mapping.bindings[id] ?? released else { return nil }
        if id.isNote {
            guard binding.function.kind == .button else { return nil }
            return .button(binding, pressed: message.isPress)
        }

        switch binding.function.kind {
        case .button:
            // Some controllers send buttons as controllers: 0 = up, anything else = down.
            return .button(binding, pressed: message.value > 0)
        case .relative:
            let steps: Int
            if mapping.centredControls.contains(id) {
                // Counted from the middle: 65 = one step clockwise, 63 = one back.
                steps = Int(message.value) - 64
            } else {
                // Two's complement in seven bits: 1 = one step clockwise, 127 = one back.
                steps = message.value < 64 ? Int(message.value) : Int(message.value) - 128
            }
            return steps == 0 ? nil : .relative(binding, steps: binding.inverted ? -steps : steps)
        case .absolute:
            coarse[id] = message.value
            let hasFine = mapping.fineControls.values.contains(id)
            let value = hasFine
                ? position(of: id, high: message.value, low: fine[id] ?? 0, binding)
                : Self.position(sevenBit: message.value, binding)
            return .absolute(binding, value: value)
        }
    }

    private static func position(sevenBit value: UInt8, _ binding: ControlBinding) -> Double {
        let position = Double(value) / 127
        return binding.inverted ? 1 - position : position
    }

    private func position(of id: ControlID, high: UInt8, low: UInt8, _ binding: ControlBinding) -> Double {
        let scale = Double(max(mapping.fullScales[id] ?? 16_383, 1))
        let position = min(Double(Int(high) << 7 | Int(low)) / scale, 1)
        return binding.inverted ? 1 - position : position
    }

    private static func position(high: UInt8, low: UInt8, _ binding: ControlBinding) -> Double {
        let position = Double(Int(high) << 7 | Int(low)) / 16_383
        return binding.inverted ? 1 - position : position
    }
}
