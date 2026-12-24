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
    /// Controllers that carry the fine half of a 14-bit fader, keyed to the
    /// controller that carries the coarse half.
    public private(set) var fineControls: [ControlID: ControlID] = [:]
    /// Lights: the note to send for the state of a function.
    public private(set) var lights: [ControlBinding: ControlID] = [:]
    /// How much track one step of the jog wheel moves while scratching, in seconds.
    public var jogSecondsPerStep: Double

    public init(name: String, jogSecondsPerStep: Double = 0.0075) {
        self.name = name
        self.jogSecondsPerStep = jogSecondsPerStep
    }

    /// Assigns a control. Several controls may share a function.
    public mutating func bind(_ id: ControlID, to binding: ControlBinding, fine: ControlID? = nil) {
        bindings[id] = binding
        fineControls = fineControls.filter { $0.value != id && $0.key != id }
        if let fine { fineControls[fine] = id }
    }

    /// Assigns a control chosen by the user: it replaces whatever did
    /// `binding` before, so a function ends up on exactly that control.
    public mutating func learn(_ id: ControlID, for binding: ControlBinding) {
        unbind(binding)
        bind(id, to: binding)
    }

    public mutating func unbind(_ binding: ControlBinding) {
        for (id, existing) in bindings where existing == binding {
            bindings[id] = nil
            fineControls = fineControls.filter { $0.value != id }
        }
    }

    public mutating func setLight(_ id: ControlID, for binding: ControlBinding) {
        lights[binding] = id
    }

    public func control(for binding: ControlBinding) -> ControlID? {
        bindings.first { $0.value == binding }?.key
    }

    /// The message that switches the light of `binding` on or off, if it has one.
    public func lightMessage(for binding: ControlBinding, on: Bool) -> MIDIMessage? {
        guard let id = lights[binding] else { return nil }
        return MIDIMessage(kind: .noteOn, channel: id.channel, number: id.number, value: on ? 0x7F : 0)
    }
}

/// Turns incoming messages into events using a mapping. Keeps the state that
/// 14-bit faders need between their two messages.
public struct ControllerTranslator: Sendable {
    public var mapping: ControllerMapping
    private var coarse: [ControlID: UInt8] = [:]
    private var fine: [ControlID: UInt8] = [:]

    public init(mapping: ControllerMapping) {
        self.mapping = mapping
    }

    public mutating func translate(_ message: MIDIMessage) -> ControlEvent? {
        let id = ControlID(message)

        // Fine half of a 14-bit control: remember it, and refine the last
        // coarse position if there is one.
        if !id.isNote, let coarseID = mapping.fineControls[id] {
            fine[coarseID] = message.value
            guard let binding = mapping.bindings[coarseID], let high = coarse[coarseID] else { return nil }
            return .absolute(binding, value: Self.position(high: high, low: message.value, binding))
        }

        guard let binding = mapping.bindings[id] else { return nil }
        if id.isNote {
            guard binding.function.kind == .button else { return nil }
            return .button(binding, pressed: message.isPress)
        }

        switch binding.function.kind {
        case .button:
            // Some controllers send buttons as controllers: 0 = up, anything else = down.
            return .button(binding, pressed: message.value > 0)
        case .relative:
            // Two's complement in seven bits: 1 = one step clockwise, 127 = one back.
            let steps = message.value < 64 ? Int(message.value) : Int(message.value) - 128
            return steps == 0 ? nil : .relative(binding, steps: binding.inverted ? -steps : steps)
        case .absolute:
            coarse[id] = message.value
            let hasFine = mapping.fineControls.values.contains(id)
            let value = hasFine
                ? Self.position(high: message.value, low: fine[id] ?? 0, binding)
                : Self.position(sevenBit: message.value, binding)
            return .absolute(binding, value: value)
        }
    }

    private static func position(sevenBit value: UInt8, _ binding: ControlBinding) -> Double {
        let position = Double(value) / 127
        return binding.inverted ? 1 - position : position
    }

    private static func position(high: UInt8, low: UInt8, _ binding: ControlBinding) -> Double {
        let position = Double(Int(high) << 7 | Int(low)) / 16_383
        return binding.inverted ? 1 - position : position
    }
}
