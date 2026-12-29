import Controllers
import XCTest

final class ControllersTests: XCTestCase {
    private func note(_ channel: UInt8, _ number: UInt8, _ velocity: UInt8 = 0x7F) -> MIDIMessage {
        MIDIMessage(kind: .noteOn, channel: channel, number: number, value: velocity)
    }

    private func controller(_ channel: UInt8, _ number: UInt8, _ value: UInt8) -> MIDIMessage {
        MIDIMessage(kind: .controlChange, channel: channel, number: number, value: value)
    }

    // MARK: - Messages

    func testStatusBytesAndPacketWords() {
        let message = MIDIMessage(status: 0x92, data1: 0x07, data2: 0x7F)
        XCTAssertEqual(message, note(2, 7))
        XCTAssertEqual(message?.status, 0x92)
        XCTAssertEqual(message?.universalPacketWord, 0x2092_077F)
        XCTAssertEqual(MIDIMessage(universalPacketWord: 0x20B1_0840), controller(1, 8, 0x40))
        XCTAssertNil(MIDIMessage(universalPacketWord: 0x1000_0000)) // not channel voice
        XCTAssertEqual(MIDIMessage(universalPacketWord: 0x20E0_0000)?.kind, .pitchBend)
        XCTAssertNil(MIDIMessage(universalPacketWord: 0x20A0_0000)) // key pressure: not handled
        XCTAssertNil(MIDIMessage(status: 0x90, data1: 0x80, data2: 0))
    }

    func testPressAndRelease() {
        XCTAssertTrue(note(0, 1).isPress)
        XCTAssertFalse(note(0, 1, 0).isPress) // note-on with velocity 0 is a release
        XCTAssertFalse(MIDIMessage(kind: .noteOff, channel: 0, number: 1, value: 64).isPress)
    }

    func testByteStreamParsing() {
        let bytes: [UInt8] = [
            0x91, 0x07, 0x7F, // note on
            0x07, 0x00, // running status: same note, velocity 0
            0xF8, // realtime byte in between
            0xB1, 0x08, 0xF8, 0x40, // controller with a realtime byte inside
            0xC0, 0x05, // program change: skipped
            0x81, 0x07, 0x00, // note off
        ]
        XCTAssertEqual(MIDIMessage.parse(bytes: bytes), [
            note(1, 7), note(1, 7, 0), controller(1, 8, 0x40),
            MIDIMessage(kind: .noteOff, channel: 1, number: 7, value: 0),
        ])
    }

    // MARK: - Translation

    func testButtonsKnobsAndWheels() {
        var mapping = ControllerMapping(name: "Prueba")
        let play = ControlBinding(.play, deck: 0)
        let volume = ControlBinding(.volume, deck: 1)
        let jog = ControlBinding(.jogScratch, deck: 0)
        mapping.bind(.note(1, 7), to: play)
        mapping.bind(.controller(2, 0), to: volume)
        mapping.bind(.controller(1, 10), to: jog)
        var translator = ControllerTranslator(mapping: mapping)

        XCTAssertEqual(translator.translate(note(1, 7)), .button(play, pressed: true))
        XCTAssertEqual(translator.translate(note(1, 7, 0)), .button(play, pressed: false))
        XCTAssertEqual(translator.translate(controller(2, 0, 127)), .absolute(volume, value: 1))
        XCTAssertEqual(translator.translate(controller(2, 0, 0)), .absolute(volume, value: 0))
        XCTAssertEqual(translator.translate(controller(1, 10, 1)), .relative(jog, steps: 1))
        XCTAssertEqual(translator.translate(controller(1, 10, 3)), .relative(jog, steps: 3))
        XCTAssertEqual(translator.translate(controller(1, 10, 127)), .relative(jog, steps: -1))
        XCTAssertEqual(translator.translate(controller(1, 10, 125)), .relative(jog, steps: -3))
        XCTAssertNil(translator.translate(note(3, 7))) // not mapped
        XCTAssertNil(translator.translate(note(2, 0))) // a note where a fader is mapped
    }

    func testFourteenBitFader() {
        var mapping = ControllerMapping(name: "Prueba")
        let tempo = ControlBinding(.tempo, deck: 0)
        mapping.bind(.controller(1, 0x08), to: tempo, fine: .controller(1, 0x28))
        var translator = ControllerTranslator(mapping: mapping)

        XCTAssertNil(translator.translate(controller(1, 0x28, 0x7F))) // fine half first: wait
        XCTAssertEqual(translator.translate(controller(1, 0x08, 0x7F)), .absolute(tempo, value: 1))
        XCTAssertEqual(translator.translate(controller(1, 0x28, 0x00)), .absolute(tempo, value: 16_256.0 / 16_383))
        XCTAssertEqual(translator.translate(controller(1, 0x08, 0x40)), .absolute(tempo, value: 8_192.0 / 16_383))
    }

    func testInvertedFader() {
        var mapping = ControllerMapping(name: "Prueba")
        let tempo = ControlBinding(.tempo, deck: 0, inverted: true)
        mapping.bind(.controller(1, 8), to: tempo)
        var translator = ControllerTranslator(mapping: mapping)
        XCTAssertEqual(translator.translate(controller(1, 8, 127)), .absolute(tempo, value: 0))
    }

    func testLearningMovesAFunctionToTheNewControl() {
        var mapping = ControllerMapping(name: "Prueba")
        let play = ControlBinding(.play, deck: 0)
        mapping.bind(.note(1, 7), to: play)
        mapping.bind(.note(4, 7), to: play) // presets may put a function on two controls
        XCTAssertEqual(mapping.bindings.count, 2)

        mapping.learn(.note(9, 60), for: play)
        XCTAssertEqual(mapping.bindings, [.note(9, 60): play])
        XCTAssertEqual(mapping.control(for: play), .note(9, 60))

        mapping.unbind(play)
        XCTAssertTrue(mapping.bindings.isEmpty)
    }

    func testMappingSurvivesSaving() throws {
        let mapping = ControllerMapping.herculesInpulse300
        let data = try JSONEncoder().encode(mapping)
        XCTAssertEqual(try JSONDecoder().decode(ControllerMapping.self, from: data), mapping)
    }

    // MARK: - Hercules DJControl Inpulse 300

    func testInpulse300Preset() {
        var translator = ControllerTranslator(mapping: .herculesInpulse300)

        XCTAssertEqual(translator.translate(note(1, 0x07)), .button(ControlBinding(.play, deck: 0), pressed: true))
        XCTAssertEqual(translator.translate(note(2, 0x06)), .button(ControlBinding(.cue, deck: 1), pressed: true))
        XCTAssertEqual(translator.translate(note(2, 0x0C)), .button(ControlBinding(.headphoneCue, deck: 1), pressed: true))
        XCTAssertEqual(translator.translate(note(5, 0x0A)), .button(ControlBinding(.loopDouble, deck: 1), pressed: true))
        XCTAssertEqual(translator.translate(controller(0, 0x00, 0)), .absolute(ControlBinding(.crossfader), value: 0))
        XCTAssertEqual(translator.translate(controller(0, 0x01, 0x7F)), .relative(ControlBinding(.browse), steps: -1))
        XCTAssertEqual(translator.translate(controller(2, 0x04, 127)), .absolute(ControlBinding(.eqHigh, deck: 1), value: 1))

        // Jog wheel: touch, turn, and the same with SHIFT held.
        XCTAssertEqual(translator.translate(note(1, 0x08)), .button(ControlBinding(.jogTouch, deck: 0), pressed: true))
        XCTAssertEqual(translator.translate(controller(1, 0x0A, 0x01)), .relative(ControlBinding(.jogScratch, deck: 0), steps: 1))
        XCTAssertEqual(translator.translate(controller(2, 0x09, 0x7F)), .relative(ControlBinding(.jogBend, deck: 1), steps: -1))
        XCTAssertEqual(translator.translate(controller(4, 0x0A, 0x01)), .relative(ControlBinding(.jogScratch, deck: 0), steps: 1))

        // Pads.
        XCTAssertEqual(translator.translate(note(6, 0x03)), .button(ControlBinding(.hotCue, deck: 0, parameter: 3), pressed: true))
        XCTAssertEqual(translator.translate(note(7, 0x0F)), .button(ControlBinding(.clearHotCue, deck: 1, parameter: 7), pressed: true))
        XCTAssertEqual(translator.translate(note(6, 0x12)), .button(ControlBinding(.loopRoll, deck: 0, parameter: 0.5), pressed: true))
        XCTAssertEqual(translator.translate(note(7, 0x32)), .button(ControlBinding(.samplerPad, parameter: 2), pressed: true))
        XCTAssertEqual(translator.translate(note(6, 0x74)), .button(ControlBinding(.beatJumpBack, deck: 0, parameter: 4), pressed: true))
        XCTAssertEqual(translator.translate(note(6, 0x75)), .button(ControlBinding(.beatJumpForward, deck: 0, parameter: 4), pressed: true))

        // Tempo fader in 14 bits.
        _ = translator.translate(controller(1, 0x28, 0x7F))
        XCTAssertEqual(translator.translate(controller(1, 0x08, 0x7F)), .absolute(ControlBinding(.tempo, deck: 0), value: 1))

        // Lights.
        let mapping = ControllerMapping.herculesInpulse300
        XCTAssertEqual(mapping.lightMessage(for: ControlBinding(.play, deck: 1), on: true), note(2, 0x07))
        XCTAssertEqual(mapping.lightMessage(for: ControlBinding(.hotCue, deck: 0, parameter: 2), on: false), note(6, 0x02, 0))
        XCTAssertNil(mapping.lightMessage(for: ControlBinding(.load, deck: 0), on: true))
        XCTAssertEqual(mapping.jogSecondsPerStep, 1.8 / 248, accuracy: 1e-12)
    }
}
