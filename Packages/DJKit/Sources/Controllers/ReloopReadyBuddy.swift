import Foundation

extension ControllerMapping {
    /// Reloop Ready.
    public static var reloopReady: ControllerMapping {
        // The Mixxx mapping counts 300 steps to a turn of the wheel.
        reloop(name: "Reloop Ready", stepsPerTurn: 300, isReady: true)
    }

    /// Reloop Buddy.
    public static var reloopBuddy: ControllerMapping {
        // 360 is what a community mapping uses; nobody claims it is exact.
        reloop(name: "Reloop Buddy", stepsPerTurn: 360, isReady: false)
    }

    /// The two models share one scheme; the Buddy lacks the gain knob, the
    /// key lock button and the effect buttons of the Ready.
    ///
    /// Reloop publishes no MIDI chart for them. The assignments are those
    /// recorded in the open-source Mixxx mapping for the Ready and in
    /// community mappings for the Buddy; they have not been checked here
    /// against the hardware.
    ///
    /// Channels (counting from 0): 0 and 1 = decks, 4 and 5 = their pads and
    /// loop knob, 8 and 9 = effects, 14 = browser, crossfader and master. The
    /// controller handles SHIFT itself. The pads send the same notes in every
    /// pad mode, so here they are always hot cues. The tempo fader is 10-bit,
    /// in two controllers that are not 0x20 apart.
    private static func reloop(name: String, stepsPerTurn: Double, isReady: Bool) -> ControllerMapping {
        var mapping = ControllerMapping(name: name, jogSecondsPerStep: 1.8 / stepsPerTurn)
        let mixer: UInt8 = 14

        mapping.bind(.controller(mixer, 0x08), to: ControlBinding(.crossfader))
        mapping.bind(.controller(mixer, 0x00), to: ControlBinding(.browse))
        mapping.bind(.controller(mixer, 0x0A), to: ControlBinding(.masterVolume))
        mapping.bind(.controller(mixer, 0x0C), to: ControlBinding(.phonesVolume))
        mapping.bind(.controller(mixer, 0x0D), to: ControlBinding(.cueMix))

        for deck in 0..<2 {
            let channel = UInt8(deck)
            let pads = UInt8(4 + deck)
            let effects = UInt8(8 + deck)
            func on(_ function: ControlFunction, _ parameter: Double = 0) -> ControlBinding {
                ControlBinding(function, deck: deck, parameter: parameter)
            }

            var buttons: [(UInt8, ControlFunction)] = [
                (0x00, .play), (0x01, .cue), (0x02, .sync), (0x1B, .headphoneCue),
            ]
            if isReady { buttons.append((0x0D, .keyLock)) }
            for (number, function) in buttons {
                mapping.bind(.note(channel, number), to: on(function))
                mapping.setLight(.note(channel, number), for: on(function))
            }
            mapping.bind(.note(channel, 0x06), to: on(.jogTouch))
            mapping.bind(.note(mixer, UInt8(0x02 + deck)), to: on(.load))
            // Pressing the loop knob sets or leaves a loop.
            mapping.bind(.note(pads, 0x40), to: on(.loopToggle))

            mapping.bind(.controller(channel, 0x1C), to: on(.volume))
            mapping.bind(.controller(channel, 0x17), to: on(.eqHigh))
            mapping.bind(.controller(channel, 0x19), to: on(.eqLow))
            mapping.bind(.controller(channel, 0x1A), to: on(.filter))
            // The "+" end sends the larger value.
            mapping.bind(.controller(channel, 0x09), to: on(.tempo), fine: .controller(channel, 0x3F), fullScale: 1023)
            // One message whether or not the top is touched.
            mapping.bind(.controller(channel, 0x06), to: on(.jogScratch))

            if isReady {
                mapping.bind(.controller(channel, 0x16), to: on(.trim))
                // FX1 switches the effect; the level knob sets how much.
                mapping.bind(.note(effects, 0x00), to: on(.effectToggle))
                mapping.setLight(.note(effects, 0x00), for: on(.effectToggle))
                mapping.bind(.controller(effects, 0x00), to: on(.effectAmount))
            }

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
