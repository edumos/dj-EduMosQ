import XCTest
@testable import Controllers

/// What controllers other than the Hercules need from the mapping engine.
final class OtherControllersTests: XCTestCase {
    private func note(_ channel: UInt8, _ number: UInt8, _ value: UInt8 = 0x7F) -> MIDIMessage {
        MIDIMessage(kind: .noteOn, channel: channel, number: number, value: value)
    }

    private func controller(_ channel: UInt8, _ number: UInt8, _ value: UInt8) -> MIDIMessage {
        MIDIMessage(kind: .controlChange, channel: channel, number: number, value: value)
    }

    func testPitchBendFader() throws {
        let message = try XCTUnwrap(MIDIMessage(status: 0xE1, data1: 0x7F, data2: 0x7F))
        XCTAssertEqual(message.kind, .pitchBend)
        XCTAssertEqual(ControlID(message), .bend(1))
        XCTAssertNotEqual(ControlID(message), .controller(1, 0x7F))
        XCTAssertEqual(MIDIMessage.parse(bytes: [0xE0, 0x00, 0x40]).map(ControlID.init), [.bend(0)])

        var mapping = ControllerMapping(name: "Prueba")
        let tempo = ControlBinding(.tempo, deck: 1)
        mapping.learn(from: message, for: tempo)
        var translator = ControllerTranslator(mapping: mapping)
        XCTAssertEqual(translator.translate(message), .absolute(tempo, value: 1))
        let low = try XCTUnwrap(MIDIMessage(status: 0xE1, data1: 0, data2: 0))
        XCTAssertEqual(translator.translate(low), .absolute(tempo, value: 0))
        // A button cannot sit on a pitch bend.
        mapping.learn(.bend(2), for: ControlBinding(.play, deck: 0))
        translator.mapping = mapping
        XCTAssertNil(translator.translate(MIDIMessage(kind: .pitchBend, channel: 2, number: 0, value: 64)))
    }

    func testWheelsThatCountFromTheMiddle() {
        var mapping = ControllerMapping(name: "Prueba")
        let scratch = ControlBinding(.jogScratch, deck: 0)
        let browse = ControlBinding(.browse)

        // A slow turn tells the two ways of counting apart.
        mapping.learn(from: controller(0, 0x22, 0x41), for: scratch)
        mapping.learn(from: controller(6, 0x40, 0x01), for: browse)
        XCTAssertEqual(mapping.centredControls, [.controller(0, 0x22)])

        var translator = ControllerTranslator(mapping: mapping)
        XCTAssertEqual(translator.translate(controller(0, 0x22, 0x41)), .relative(scratch, steps: 1))
        XCTAssertEqual(translator.translate(controller(0, 0x22, 0x3F)), .relative(scratch, steps: -1))
        XCTAssertEqual(translator.translate(controller(0, 0x22, 0x4A)), .relative(scratch, steps: 10))
        XCTAssertNil(translator.translate(controller(0, 0x22, 0x40)))
        XCTAssertEqual(translator.translate(controller(6, 0x40, 0x01)), .relative(browse, steps: 1))
        XCTAssertEqual(translator.translate(controller(6, 0x40, 0x7F)), .relative(browse, steps: -1))

        // Learned backwards, it is still told apart.
        mapping.learn(from: controller(0, 0x22, 0x7E), for: scratch)
        XCTAssertTrue(mapping.centredControls.isEmpty)
        mapping.learn(from: controller(0, 0x22, 0x3E), for: scratch)
        XCTAssertEqual(mapping.centredControls, [.controller(0, 0x22)])
        // Moving the function elsewhere forgets how the old control counted.
        mapping.learn(from: controller(0, 0x30, 0x02), for: scratch)
        XCTAssertTrue(mapping.centredControls.isEmpty)
    }

    func testShiftKeptByTheApp() {
        var mapping = ControllerMapping(name: "Prueba")
        let play = ControlBinding(.play, deck: 0)
        let keyLock = ControlBinding(.keyLock, deck: 0)
        let roll = ControlBinding(.loopRoll, deck: 0, parameter: 4)
        mapping.setShift(.note(0, 0x20))
        mapping.bind(.note(0, 0x00), to: play)
        mapping.bind(.note(0, 0x00), to: keyLock, shifted: true)
        mapping.bind(.note(0, 0x05), to: roll, shifted: true)
        XCTAssertTrue(mapping.needsShift(for: keyLock))
        XCTAssertFalse(mapping.needsShift(for: play))
        XCTAssertEqual(mapping.control(for: keyLock), .note(0, 0x00))

        var translator = ControllerTranslator(mapping: mapping)
        XCTAssertEqual(translator.translate(note(0, 0x00)), .button(play, pressed: true))
        XCTAssertNil(translator.translate(note(0, 0x05)))

        XCTAssertNil(translator.translate(note(0, 0x20)))
        XCTAssertTrue(translator.isShiftHeld)
        XCTAssertEqual(translator.translate(note(0, 0x00)), .button(keyLock, pressed: true))
        XCTAssertEqual(translator.translate(note(0, 0x05)), .button(roll, pressed: true))

        // SHIFT let go first: the roll still gets its release.
        XCTAssertNil(translator.translate(note(0, 0x20, 0)))
        XCTAssertFalse(translator.isShiftHeld)
        XCTAssertEqual(translator.translate(note(0, 0x05, 0)), .button(roll, pressed: false))
        XCTAssertEqual(translator.translate(note(0, 0x00)), .button(play, pressed: true))
    }

    func testHalvesOfAFineFaderFindEachOther() {
        let tempo = ControlBinding(.tempo, deck: 0)
        var translator = ControllerTranslator(mapping: ControllerMapping(name: "Prueba"))

        // Coarse half learned first.
        var mapping = ControllerMapping(name: "Prueba")
        mapping.learn(from: controller(0, 0x00, 64), for: tempo)
        XCTAssertFalse(mapping.pairHalves(.controller(0, 0x00), with: .controller(1, 0x20)))
        XCTAssertFalse(mapping.pairHalves(.controller(0, 0x00), with: .controller(0, 0x21)))
        XCTAssertTrue(mapping.pairHalves(.controller(0, 0x00), with: .controller(0, 0x20)))
        XCTAssertEqual(mapping.fineControls, [.controller(0, 0x20): .controller(0, 0x00)])
        translator.mapping = mapping
        XCTAssertEqual(translator.translate(controller(0, 0x00, 127)), .absolute(tempo, value: Double(127 << 7) / 16_383))
        XCTAssertEqual(translator.translate(controller(0, 0x20, 127)), .absolute(tempo, value: 1))

        // Fine half learned first: the control becomes the coarse one.
        mapping = ControllerMapping(name: "Prueba")
        mapping.learn(from: controller(0, 0x20, 5), for: tempo)
        XCTAssertTrue(mapping.pairHalves(.controller(0, 0x20), with: .controller(0, 0x00)))
        XCTAssertEqual(mapping.bindings, [.controller(0, 0x00): tempo])
        XCTAssertEqual(mapping.fineControls, [.controller(0, 0x20): .controller(0, 0x00)])

        // A neighbour that already does something is not a half.
        mapping = ControllerMapping(name: "Prueba")
        mapping.bind(.controller(0, 0x24), to: ControlBinding(.filter, deck: 0))
        mapping.learn(from: controller(0, 0x04, 64), for: tempo)
        XCTAssertFalse(mapping.pairHalves(.controller(0, 0x04), with: .controller(0, 0x24)))
    }

    func testInvertingAFader() {
        var mapping = ControllerMapping(name: "Prueba")
        let tempo = ControlBinding(.tempo, deck: 0)
        mapping.learn(from: controller(0, 0x00, 64), for: tempo)
        XCTAssertFalse(mapping.isInverted(tempo))
        mapping.invert(tempo)
        XCTAssertTrue(mapping.isInverted(tempo))
        XCTAssertEqual(mapping.control(for: tempo), .controller(0, 0x00))
        var translator = ControllerTranslator(mapping: mapping)
        XCTAssertEqual(translator.translate(controller(0, 0x00, 127))?.binding.function, .tempo)
        if case .absolute(_, let value)? = translator.translate(controller(0, 0x00, 127)) {
            XCTAssertEqual(value, 0)
        } else {
            XCTFail("no position")
        }
        // Learning it again starts the right way round.
        mapping.learn(from: controller(0, 0x01, 64), for: tempo)
        XCTAssertFalse(mapping.isInverted(tempo))
        XCTAssertEqual(mapping.bindings.count, 1)
    }

    func testMappingsFromBeforeStillOpen() throws {
        let old = """
        {"name":"Vieja","bindings":[],"fineControls":[],"lights":[],"jogSecondsPerStep":0.007}
        """
        let mapping = try JSONDecoder().decode(ControllerMapping.self, from: Data(old.utf8))
        XCTAssertEqual(mapping.name, "Vieja")
        XCTAssertTrue(mapping.shiftControls.isEmpty)
        XCTAssertTrue(mapping.centredControls.isEmpty)

        var full = ControllerMapping(name: "Nueva")
        full.setShift(.note(0, 1))
        full.bind(.controller(0, 2), to: ControlBinding(.browse), centred: true)
        full.bind(.note(0, 3), to: ControlBinding(.keyLock, deck: 1), shifted: true)
        XCTAssertEqual(try JSONDecoder().decode(ControllerMapping.self, from: JSONEncoder().encode(full)), full)
    }

    func testEveryPresetIsSoundAndFound() {
        XCTAssertFalse(ControllerPreset.all.isEmpty)
        XCTAssertEqual(Set(ControllerPreset.all.map(\.id)).count, ControllerPreset.all.count)
        for preset in ControllerPreset.all {
            let mapping = preset.mapping
            XCTAssertEqual(mapping.name, preset.name)
            XCTAssertFalse(mapping.isEmpty, preset.name)
            for deck in 0..<2 {
                for function in [ControlFunction.play, .cue, .volume, .eqLow, .eqHigh, .tempo, .jogScratch] {
                    XCTAssertNotNil(mapping.control(for: ControlBinding(function, deck: deck)), "\(preset.name) \(function) \(deck)")
                }
                XCTAssertNotNil(mapping.control(for: ControlBinding(.hotCue, deck: deck, parameter: 0)), preset.name)
            }
            XCTAssertNotNil(mapping.control(for: ControlBinding(.crossfader)), preset.name)
            // Fine halves and SHIFT buttons do nothing else.
            for fine in mapping.fineControls.keys { XCTAssertNil(mapping.bindings[fine], preset.name) }
            for shift in mapping.shiftControls { XCTAssertNil(mapping.bindings[shift], preset.name) }
            // Lights belong to functions the mapping has.
            for binding in mapping.lights.keys { XCTAssertNotNil(mapping.control(for: binding), "\(preset.name) \(binding)") }
        }
        XCTAssertEqual(ControllerPreset.preset(forDevice: "DJControl Inpulse 300")?.name, ControllerMapping.herculesInpulse300.name)
        XCTAssertNil(ControllerPreset.preset(forDevice: "Teclado cualquiera"))
    }

    func testPioneerPreset() {
        var translator = ControllerTranslator(mapping: .pioneerDDJFLX4)
        XCTAssertEqual(translator.translate(note(0, 0x0B)), .button(ControlBinding(.play, deck: 0), pressed: true))
        XCTAssertEqual(translator.translate(note(1, 0x0B, 0)), .button(ControlBinding(.play, deck: 1), pressed: false))
        XCTAssertEqual(translator.translate(note(6, 0x47)), .button(ControlBinding(.load, deck: 1), pressed: true))
        XCTAssertEqual(translator.translate(note(9, 0x03)), .button(ControlBinding(.hotCue, deck: 1, parameter: 3), pressed: true))
        XCTAssertEqual(translator.translate(note(8, 0x03)), .button(ControlBinding(.clearHotCue, deck: 0, parameter: 3), pressed: true))
        XCTAssertEqual(translator.translate(note(5, 0x47)), .button(ControlBinding(.effectToggle, deck: 1), pressed: true))
        // Wheels count from the middle; the browse knob does not.
        XCTAssertEqual(translator.translate(controller(0, 0x22, 0x43)), .relative(ControlBinding(.jogScratch, deck: 0), steps: 3))
        XCTAssertEqual(translator.translate(controller(1, 0x21, 0x3F)), .relative(ControlBinding(.jogBend, deck: 1), steps: -1))
        XCTAssertEqual(translator.translate(controller(6, 0x40, 0x7F)), .relative(ControlBinding(.browse), steps: -1))
        // Faders in two halves, the filter of deck 2 on the mixer's channel.
        XCTAssertNotNil(translator.translate(controller(0, 0x00, 0x7F)))
        XCTAssertEqual(translator.translate(controller(0, 0x20, 0x7F)), .absolute(ControlBinding(.tempo, deck: 0), value: 1))
        XCTAssertEqual(translator.translate(controller(6, 0x18, 0)), .absolute(ControlBinding(.filter, deck: 1), value: 0))
        // The DDJ-400 has its effect button on one channel for both decks: left alone.
        XCTAssertNil(ControllerMapping.pioneerDDJ400.control(for: ControlBinding(.effectToggle, deck: 0)))
        XCTAssertEqual(ControllerPreset.preset(forDevice: "DDJ-FLX4")?.id, "pioneer-ddj-flx4")
        XCTAssertEqual(ControllerPreset.preset(forDevice: "Pioneer DDJ-400 MIDI")?.id, "pioneer-ddj-400")
    }

    func testNumarkPreset() {
        var translator = ControllerTranslator(mapping: .numarkMixtrackProFX)
        XCTAssertEqual(translator.translate(note(1, 0x00)), .button(ControlBinding(.play, deck: 1), pressed: true))
        // These let go with a real note-off.
        let release = MIDIMessage(kind: .noteOff, channel: 0, number: 0x01, value: 0)
        XCTAssertEqual(translator.translate(release), .button(ControlBinding(.cue, deck: 0), pressed: false))
        XCTAssertEqual(translator.translate(note(15, 0x03)), .button(ControlBinding(.load, deck: 1), pressed: true))
        XCTAssertEqual(translator.translate(note(5, 0x14)), .button(ControlBinding(.hotCue, deck: 1, parameter: 0), pressed: true))
        XCTAssertEqual(translator.translate(controller(0, 0x06, 0x7E)), .relative(ControlBinding(.jogScratch, deck: 0), steps: -2))
        XCTAssertEqual(translator.translate(controller(15, 0x08, 127)), .absolute(ControlBinding(.crossfader), value: 1))
        // Unlit buttons stay faintly lit.
        XCTAssertEqual(ControllerMapping.numarkMixtrackProFX.lightMessage(for: ControlBinding(.play, deck: 0), on: false)?.value, 1)
        // The two models differ in the headphone knobs.
        XCTAssertEqual(ControllerMapping.numarkMixtrackProFX.control(for: ControlBinding(.cueMix)), .controller(14, 0x27))
        XCTAssertEqual(ControllerMapping.numarkMixtrackPlatinumFX.control(for: ControlBinding(.cueMix)), .controller(15, 0x0D))
        XCTAssertEqual(ControllerPreset.preset(forDevice: "MixTrack Platinum FX")?.id, "numark-mixtrack-platinum-fx")
    }

    func testReloopPreset() {
        var translator = ControllerTranslator(mapping: .reloopReady)
        XCTAssertEqual(translator.translate(note(14, 0x02)), .button(ControlBinding(.load, deck: 0), pressed: true))
        XCTAssertEqual(translator.translate(note(4, 0x40)), .button(ControlBinding(.loopToggle, deck: 0), pressed: true))
        // A 10-bit tempo fader: 1023 is the end of its travel.
        let tempo = ControlBinding(.tempo, deck: 1)
        XCTAssertEqual(translator.translate(controller(1, 0x09, 0x07)), .absolute(tempo, value: Double(7 << 7) / 1023))
        XCTAssertEqual(translator.translate(controller(1, 0x3F, 0x7F)), .absolute(tempo, value: 1))
        XCTAssertEqual(translator.translate(controller(1, 0x09, 0x00)), .absolute(tempo, value: 127.0 / 1023))
        XCTAssertEqual(translator.translate(controller(1, 0x3F, 0x00)), .absolute(tempo, value: 0))
        // What the Buddy lacks.
        XCTAssertNotNil(ControllerMapping.reloopReady.control(for: ControlBinding(.trim, deck: 0)))
        XCTAssertNil(ControllerMapping.reloopBuddy.control(for: ControlBinding(.trim, deck: 0)))
        XCTAssertNil(ControllerMapping.reloopBuddy.control(for: ControlBinding(.keyLock, deck: 0)))
        XCTAssertEqual(ControllerPreset.preset(forDevice: "Reloop Buddy")?.id, "reloop-buddy")
    }
}
