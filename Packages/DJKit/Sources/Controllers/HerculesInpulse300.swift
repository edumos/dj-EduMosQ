import Foundation

extension ControllerMapping {
    /// Hercules DJControl Inpulse 300.
    ///
    /// The assignments come from the controller's published MIDI behaviour as
    /// recorded in the open-source Mixxx mapping for it; they have not been
    /// checked here against the hardware.
    ///
    /// Channels (counting from 0): 0 = browser and crossfader, 1 and 2 = deck
    /// A and B, 4 and 5 = the same with SHIFT held, 6 and 7 = pads of deck A and B.
    public static var herculesInpulse300: ControllerMapping {
        // The wheel reports 248 steps per turn; a turn at 33⅓ rpm lasts 1.8 s.
        var mapping = ControllerMapping(name: "Hercules DJControl Inpulse 300", jogSecondsPerStep: 1.8 / 248)

        mapping.bind(.controller(0, 0x00), to: ControlBinding(.crossfader))
        mapping.bind(.controller(0, 0x01), to: ControlBinding(.browse))

        for deck in 0..<2 {
            let channel = UInt8(1 + deck)
            let shifted = UInt8(4 + deck)
            let pads = UInt8(6 + deck)
            func on(_ function: ControlFunction, _ parameter: Double = 0) -> ControlBinding {
                ControlBinding(function, deck: deck, parameter: parameter)
            }

            // Transport and mode buttons, with their lights.
            let buttons: [(UInt8, ControlFunction)] = [
                (0x07, .play), (0x06, .cue), (0x05, .sync), (0x0C, .headphoneCue), (0x0D, .load),
                (0x01, .slip), (0x02, .quantize), (0x09, .loopIn), (0x0A, .loopOut),
                (0x00, .effectToggle), (0x08, .jogTouch),
            ]
            for (number, function) in buttons {
                mapping.bind(.note(channel, number), to: on(function))
            }
            for (number, function) in buttons where function != .load && function != .jogTouch && function != .loopOut {
                mapping.setLight(.note(channel, number), for: on(function))
            }

            // With SHIFT.
            mapping.bind(.note(shifted, 0x09), to: on(.loopHalve))
            mapping.bind(.note(shifted, 0x0A), to: on(.loopDouble))
            mapping.bind(.note(shifted, 0x05), to: on(.keyLock))
            mapping.bind(.note(shifted, 0x08), to: on(.jogTouch))
            mapping.bind(.controller(shifted, 0x0A), to: on(.jogScratch))
            mapping.bind(.controller(shifted, 0x09), to: on(.jogBend))

            // Mixer channel and tempo fader (14-bit).
            mapping.bind(.controller(channel, 0x00), to: on(.volume))
            mapping.bind(.controller(channel, 0x01), to: on(.filter))
            mapping.bind(.controller(channel, 0x02), to: on(.eqLow))
            mapping.bind(.controller(channel, 0x03), to: on(.eqMid))
            mapping.bind(.controller(channel, 0x04), to: on(.eqHigh))
            mapping.bind(.controller(channel, 0x05), to: on(.trim))
            mapping.bind(.controller(channel, 0x08), to: on(.tempo), fine: .controller(channel, 0x28))

            // Jog wheel: 0x0A while the top is touched, 0x09 from the edge.
            mapping.bind(.controller(channel, 0x0A), to: on(.jogScratch))
            mapping.bind(.controller(channel, 0x09), to: on(.jogBend))

            // Pads. Each pad mode of the controller sends its own notes.
            let rollBeats: [Double] = [0.125, 0.25, 0.5, 1, 2, 4, 8, 16]
            let jumpBeats: [Double] = [1, 2, 4, 8]
            for pad in 0..<8 {
                let offset = UInt8(pad)
                mapping.bind(.note(pads, 0x00 + offset), to: on(.hotCue, Double(pad)))
                mapping.setLight(.note(pads, 0x00 + offset), for: on(.hotCue, Double(pad)))
                mapping.bind(.note(pads, 0x08 + offset), to: on(.clearHotCue, Double(pad)))
                mapping.bind(.note(pads, 0x10 + offset), to: on(.loopRoll, rollBeats[pad]))
                // Sampler mode: both decks' pads play the same eight sounds.
                mapping.bind(.note(pads, 0x30 + offset), to: ControlBinding(.samplerPad, parameter: Double(pad)))
                mapping.bind(.note(pads, 0x38 + offset), to: ControlBinding(.samplerStop, parameter: Double(pad)))
                if deck == 0 {
                    mapping.setLight(.note(pads, 0x30 + offset), for: ControlBinding(.samplerPad, parameter: Double(pad)))
                }
                let jump = on(pad % 2 == 0 ? .beatJumpBack : .beatJumpForward, jumpBeats[pad / 2])
                mapping.bind(.note(pads, 0x70 + offset), to: jump)
            }
        }
        return mapping
    }
}
