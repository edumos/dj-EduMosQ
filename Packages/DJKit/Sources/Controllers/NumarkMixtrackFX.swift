import Foundation

extension ControllerMapping {
    /// Numark Mixtrack Pro FX.
    public static var numarkMixtrackProFX: ControllerMapping {
        numarkMixtrackFX(name: "Numark Mixtrack Pro FX", phones: .controller(14, 0x2F), cueMix: .controller(14, 0x27))
    }

    /// Numark Mixtrack Platinum FX, decks 1 and 2.
    public static var numarkMixtrackPlatinumFX: ControllerMapping {
        numarkMixtrackFX(name: "Numark Mixtrack Platinum FX", phones: .controller(15, 0x0C), cueMix: .controller(15, 0x0D))
    }

    /// The two models send the same but for the headphone knobs.
    ///
    /// Numark publishes no MIDI chart for them: the assignments are those
    /// recorded in the open-source Mixxx mappings for these controllers, and
    /// have not been checked here against the hardware.
    ///
    /// Channels (counting from 0): 0 and 1 = decks, 4 and 5 = their pads and
    /// loop buttons, 14 = master, 15 = browser and crossfader. The controller
    /// handles SHIFT itself and sends other notes while it is held. The pads
    /// send the same notes in every pad mode, so here they are always hot
    /// cues. The FX section is left unassigned.
    private static func numarkMixtrackFX(name: String, phones: ControlID, cueMix: ControlID) -> ControllerMapping {
        // The scripts scratch with 1024 steps to a turn; a turn at 33⅓ rpm lasts 1.8 s.
        var mapping = ControllerMapping(name: name, jogSecondsPerStep: 1.8 / 1024)
        mapping.lightOffValue = 0x01

        mapping.bind(.controller(15, 0x08), to: ControlBinding(.crossfader))
        mapping.bind(.controller(15, 0x00), to: ControlBinding(.browse))
        mapping.bind(.controller(14, 0x23), to: ControlBinding(.masterVolume))
        mapping.bind(phones, to: ControlBinding(.phonesVolume))
        mapping.bind(cueMix, to: ControlBinding(.cueMix))

        for deck in 0..<2 {
            let channel = UInt8(deck)
            let pads = UInt8(4 + deck)
            func on(_ function: ControlFunction, _ parameter: Double = 0) -> ControlBinding {
                ControlBinding(function, deck: deck, parameter: parameter)
            }

            let buttons: [(UInt8, ControlFunction)] = [
                (0x00, .play), (0x01, .cue), (0x02, .sync), (0x1B, .headphoneCue),
            ]
            for (number, function) in buttons {
                mapping.bind(.note(channel, number), to: on(function))
                mapping.setLight(.note(channel, number), for: on(function))
            }
            mapping.bind(.note(channel, 0x06), to: on(.jogTouch))
            // SHIFT + PITCH BEND + is the key lock.
            mapping.bind(.note(channel, 0x2B), to: on(.keyLock))
            mapping.bind(.note(15, UInt8(0x02 + deck)), to: on(.load))

            // Loop buttons; with SHIFT, 1/2X and 2X set the ends by hand.
            mapping.bind(.note(pads, 0x40), to: on(.loopToggle))
            mapping.setLight(.note(pads, 0x40), for: on(.loopToggle))
            mapping.bind(.note(pads, 0x34), to: on(.loopHalve))
            mapping.bind(.note(pads, 0x35), to: on(.loopDouble))
            mapping.bind(.note(pads, 0x36), to: on(.loopIn))
            mapping.bind(.note(pads, 0x37), to: on(.loopOut))

            mapping.bind(.controller(channel, 0x1C), to: on(.volume))
            mapping.bind(.controller(channel, 0x16), to: on(.trim))
            mapping.bind(.controller(channel, 0x17), to: on(.eqHigh))
            mapping.bind(.controller(channel, 0x18), to: on(.eqMid))
            mapping.bind(.controller(channel, 0x19), to: on(.eqLow))
            mapping.bind(.controller(channel, 0x1A), to: on(.filter))
            // 14-bit. Which end is the faster one is not written anywhere
            // we could read: if it comes out backwards, invert it in settings.
            mapping.bind(.controller(channel, 0x09), to: on(.tempo), fine: .controller(channel, 0x29))
            // One message whether or not the top is touched.
            mapping.bind(.controller(channel, 0x06), to: on(.jogScratch))

            for pad in 0..<8 {
                let offset = UInt8(pad)
                mapping.bind(.note(pads, 0x14 + offset), to: on(.hotCue, Double(pad)))
                mapping.setLight(.note(pads, 0x14 + offset), for: on(.hotCue, Double(pad)))
                mapping.bind(.note(pads, 0x1C + offset), to: on(.clearHotCue, Double(pad)))
            }
        }
        return mapping
    }
}
