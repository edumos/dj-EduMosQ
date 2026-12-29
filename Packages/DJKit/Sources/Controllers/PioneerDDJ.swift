import Foundation

extension ControllerMapping {
    /// Pioneer DJ DDJ-400.
    public static var pioneerDDJ400: ControllerMapping {
        pioneerDDJ(name: "Pioneer DJ DDJ-400", effectButtons: false)
    }

    /// Pioneer DJ DDJ-FLX4.
    public static var pioneerDDJFLX4: ControllerMapping {
        pioneerDDJ(name: "Pioneer DJ DDJ-FLX4", effectButtons: true)
    }

    /// The two models share nearly all of their messages.
    ///
    /// The assignments come from the maker's own "List of MIDI messages" for
    /// each model (DDJ-400 version 1.00, DDJ-FLX4 version 1.0); they have not
    /// been checked here against the hardware. The steps of the wheel per
    /// turn are not in those lists: 720 is what the open-source Mixxx mappings use.
    ///
    /// Channels (counting from 0): 0 and 1 = decks, 4 and 5 = effects,
    /// 6 = browser and mixer, 7 and 9 = pads of deck 1 and 2, 8 and 10 = the
    /// same with SHIFT held. The controller handles SHIFT and the pad modes
    /// itself, sending other notes for each. Every knob and fader is 14-bit,
    /// its fine half 0x20 above the coarse one. The wheels count from the middle.
    private static func pioneerDDJ(name: String, effectButtons: Bool) -> ControllerMapping {
        var mapping = ControllerMapping(name: name, jogSecondsPerStep: 1.8 / 720)
        let mixer: UInt8 = 6

        func fader(_ channel: UInt8, _ number: UInt8, _ binding: ControlBinding) {
            mapping.bind(.controller(channel, number), to: binding, fine: .controller(channel, number + 0x20))
        }

        fader(mixer, 0x1F, ControlBinding(.crossfader))
        fader(mixer, 0x08, ControlBinding(.masterVolume))
        fader(mixer, 0x0C, ControlBinding(.cueMix))
        fader(mixer, 0x0D, ControlBinding(.phonesVolume))
        // The browse knob counts in two's complement, unlike the wheels.
        mapping.bind(.controller(mixer, 0x40), to: ControlBinding(.browse))

        for deck in 0..<2 {
            let channel = UInt8(deck)
            let pads = UInt8(7 + deck * 2)
            let shiftedPads = pads + 1
            func on(_ function: ControlFunction, _ parameter: Double = 0) -> ControlBinding {
                ControlBinding(function, deck: deck, parameter: parameter)
            }

            let lit: [(UInt8, ControlFunction)] = [
                (0x0B, .play), (0x0C, .cue), (0x58, .sync), (0x54, .headphoneCue), (0x10, .loopIn),
            ]
            for (number, function) in lit {
                mapping.bind(.note(channel, number), to: on(function))
                mapping.setLight(.note(channel, number), for: on(function))
            }
            mapping.bind(.note(channel, 0x11), to: on(.loopOut))
            mapping.bind(.note(channel, 0x4D), to: on(.loopToggle)) // RELOOP/EXIT, or 4 BEAT/EXIT
            mapping.bind(.note(channel, 0x51), to: on(.loopHalve))
            mapping.bind(.note(channel, 0x53), to: on(.loopDouble))
            mapping.bind(.note(channel, 0x36), to: on(.jogTouch))
            mapping.bind(.note(channel, 0x67), to: on(.jogTouch)) // with SHIFT
            mapping.bind(.note(mixer, UInt8(0x46 + deck)), to: on(.load))
            if effectButtons {
                // BEAT FX ON/OFF goes out on the channel its switch points at.
                mapping.bind(.note(UInt8(4 + deck), 0x47), to: on(.effectToggle))
            }

            fader(channel, 0x00, on(.tempo)) // the larger value is the "+" end
            fader(channel, 0x13, on(.volume))
            fader(channel, 0x04, on(.trim))
            fader(channel, 0x07, on(.eqHigh))
            fader(channel, 0x0B, on(.eqMid))
            fader(channel, 0x0F, on(.eqLow))
            fader(mixer, UInt8(0x17 + deck), on(.filter))

            // Wheel: 0x22 from the top, 0x21 from the side, 0x23 from the top with vinyl mode off.
            mapping.bind(.controller(channel, 0x22), to: on(.jogScratch), centred: true)
            mapping.bind(.controller(channel, 0x21), to: on(.jogBend), centred: true)
            mapping.bind(.controller(channel, 0x23), to: on(.jogBend), centred: true)

            // Pads: each pad mode of the controller sends its own notes.
            let rollBeats: [Double] = [0.125, 0.25, 0.5, 1, 2, 4, 8, 16]
            let jumpBeats: [Double] = [1, 2, 4, 8]
            for pad in 0..<8 {
                let offset = UInt8(pad)
                mapping.bind(.note(pads, 0x00 + offset), to: on(.hotCue, Double(pad)))
                mapping.setLight(.note(pads, 0x00 + offset), for: on(.hotCue, Double(pad)))
                mapping.bind(.note(shiftedPads, 0x00 + offset), to: on(.clearHotCue, Double(pad)))
                let jump = on(pad % 2 == 0 ? .beatJumpBack : .beatJumpForward, jumpBeats[pad / 2])
                mapping.bind(.note(pads, 0x20 + offset), to: jump)
                // Sampler mode: both decks' pads play the same eight sounds.
                mapping.bind(.note(pads, 0x30 + offset), to: ControlBinding(.samplerPad, parameter: Double(pad)))
                mapping.bind(.note(shiftedPads, 0x30 + offset), to: ControlBinding(.samplerStop, parameter: Double(pad)))
                if deck == 0 {
                    mapping.setLight(.note(pads, 0x30 + offset), for: ControlBinding(.samplerPad, parameter: Double(pad)))
                }
                mapping.bind(.note(pads, 0x60 + offset), to: on(.loopRoll, rollBeats[pad]))
            }
        }
        return mapping
    }
}
