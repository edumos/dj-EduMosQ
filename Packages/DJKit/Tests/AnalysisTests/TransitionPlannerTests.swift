import Analysis
import XCTest

final class TransitionPlannerTests: XCTestCase {
    /// A track at 120 BPM drawn at ten columns a beat: 32 beats of intro (plus
    /// `lead` extra beats before the phrase grid starts), 64 at full energy,
    /// a 32-beat breakdown, 64 at full energy and a 32-beat outro.
    private func waveform(lead: Int = 0) -> WaveformData {
        let parts: [(beats: Int, low: UInt8, mid: UInt8, high: UInt8)] = [
            (32 + lead, 40, 120, 120), (64, 200, 200, 200), (32, 10, 150, 100),
            (64, 200, 200, 200), (32, 60, 80, 80),
        ]
        var low: [UInt8] = [], mid: [UInt8] = [], high: [UInt8] = []
        for part in parts {
            low += [UInt8](repeating: part.low, count: part.beats * 10)
            mid += [UInt8](repeating: part.mid, count: part.beats * 10)
            high += [UInt8](repeating: part.high, count: part.beats * 10)
        }
        return WaveformData(columnsPerSecond: 20, low: low, mid: mid, high: high)
    }

    private let grid = AnalysisResult(bpm: 120, firstBeatOffset: 0, key: nil)

    private func structure(lead: Int = 0) -> TrackStructure? {
        let waveform = waveform(lead: lead)
        return TrackStructure.analyse(
            waveform: waveform, analysis: grid, duration: Double(waveform.columnCount) / 20
        )
    }

    private func side(
        bpm: Double? = 120, key: MusicalKey? = nil, stems: Bool = false, cue: TimeInterval? = nil
    ) -> MixSide {
        MixSide(duration: 112, bpm: bpm, key: key, structure: structure(), hasStems: stems, cuePoint: cue)
    }

    func testFindsTheSections() throws {
        let found = try XCTUnwrap(structure())
        XCTAssertEqual(found.totalBeats, 224)
        XCTAssertEqual(found.phraseOffset, 0)
        XCTAssertEqual(found.sections, [
            .init(kind: .intro, startBeat: 0, beats: 32),
            .init(kind: .peak, startBeat: 32, beats: 64),
            .init(kind: .breakdown, startBeat: 96, beats: 32),
            .init(kind: .peak, startBeat: 128, beats: 64),
            .init(kind: .outro, startBeat: 192, beats: 32),
        ])
        XCTAssertEqual(found.introBeats, 32)
        XCTAssertEqual(found.outroStartBeat, 192)
        XCTAssertEqual(found.outroBeats, 32)
        XCTAssertEqual(found.mixInTime, 0, accuracy: 1e-9)
        XCTAssertEqual(found.time(ofBeat: 192), 96, accuracy: 1e-9)
        XCTAssertEqual(found.lastPhraseStart(leaving: 32), 192)
        XCTAssertGreaterThan(found.energy, 0.3)
        XCTAssertLessThan(found.energy, 0.8)
    }

    func testFindsPhrasesThatDoNotStartOnTheFirstBeat() throws {
        let found = try XCTUnwrap(structure(lead: 4))
        XCTAssertEqual(found.phraseOffset, 4)
        XCTAssertEqual(found.introBeats, 32)
        XCTAssertEqual(found.outroStartBeat, 196)
        XCTAssertEqual(found.mixInTime, 2, accuracy: 1e-9)
    }

    func testNeedsABeatGridAndSomeLength() {
        let waveform = waveform()
        let noTempo = AnalysisResult(bpm: nil, firstBeatOffset: 0, key: nil)
        XCTAssertNil(TrackStructure.analyse(waveform: waveform, analysis: noTempo, duration: 112))
        XCTAssertNil(TrackStructure.analyse(waveform: waveform, analysis: grid, duration: 20))
        XCTAssertEqual(TrackStructure.energy(of: waveform), try XCTUnwrap(structure()).energy, accuracy: 0.01)
    }

    func testBlendsOverTheOutroAndTheIntro() {
        let plan = TransitionPlanner.plan(outgoing: side(), incoming: side())
        XCTAssertEqual(plan.style, .bassSwap)
        XCTAssertTrue(plan.matchesTempo)
        XCTAssertEqual(plan.lengthBeats, 32)
        XCTAssertEqual(plan.startTime, 96, accuracy: 1e-9) // where the outro starts
        XCTAssertEqual(plan.lengthSeconds, 16, accuracy: 1e-9)
        XCTAssertEqual(plan.incomingStart, 0, accuracy: 1e-9)

        // A start point chosen by the user wins.
        let cued = TransitionPlanner.plan(outgoing: side(), incoming: side(cue: 5))
        XCTAssertEqual(cued.incomingStart, 5, accuracy: 1e-9)
    }

    func testLeavesEarlyWhenTheTrackMayNotPlayToItsEnd() {
        // Gone by one minute: the blend starts on the last phrase that fits.
        let plan = TransitionPlanner.plan(outgoing: side(), incoming: side(), leaveBy: 60)
        XCTAssertEqual(plan.lengthBeats, 32)
        XCTAssertEqual(plan.startTime, 40, accuracy: 1e-9)

        let short = TransitionPlanner.plan(outgoing: side(), incoming: side(), leaveBy: 60, longestBeats: 16)
        XCTAssertEqual(short.lengthBeats, 16)
        XCTAssertEqual(short.startTime, 48, accuracy: 1e-9)

        // A limit after the outro changes nothing.
        XCTAssertEqual(TransitionPlanner.plan(outgoing: side(), incoming: side(), leaveBy: 500).startTime, 96, accuracy: 1e-9)

        let fade = TransitionPlanner.plan(outgoing: side(), incoming: side(bpm: 140), fadeSeconds: 8, leaveBy: 60)
        XCTAssertEqual(fade.style, .filterFade)
        XCTAssertEqual(fade.startTime, 52, accuracy: 1e-9)
    }

    // MARK: - Repertoire

    func testASweepIsABlendWithAnotherColour() {
        let plan = TransitionPlanner.plan(outgoing: side(), incoming: side(), style: .filterSweep)
        XCTAssertEqual(plan.style, .filterSweep)
        XCTAssertEqual(plan.lengthBeats, 32)
        XCTAssertEqual(plan.startTime, 96, accuracy: 1e-9)

        let start = TransitionPlanner.controls(style: .filterSweep, progress: 0)
        XCTAssertEqual(start.crossfade, 0)
        XCTAssertEqual(start.incomingLow, -1)
        XCTAssertEqual(start.incomingFilter, -0.6, accuracy: 1e-6)
        XCTAssertEqual(start.outgoingFilter, 0)
        let end = TransitionPlanner.controls(style: .filterSweep, progress: 1)
        XCTAssertEqual(end.crossfade, 1, accuracy: 1e-9)
        XCTAssertEqual(end.incomingLow, 0)
        XCTAssertEqual(end.incomingFilter, 0)
        XCTAssertEqual(end.outgoingLow, -1)
        XCTAssertEqual(end.outgoingFilter, 0.8, accuracy: 1e-6)

        // Tracks that cannot be matched get a fade whatever was asked for.
        XCTAssertEqual(
            TransitionPlanner.plan(outgoing: side(), incoming: side(bpm: 140), style: .filterSweep).style, .filterFade
        )
    }

    func testARollEndsOnThePhraseWhereTheNewTrackLands() {
        let plan = TransitionPlanner.plan(outgoing: side(), incoming: side(), style: .rollDrop)
        XCTAssertEqual(plan.style, .rollDrop)
        XCTAssertEqual(plan.lengthBeats, 8)
        // Eight beats up to where the outro starts.
        XCTAssertEqual(plan.startTime, 92, accuracy: 1e-9)
        XCTAssertEqual(plan.lengthSeconds, 4, accuracy: 1e-9)
        // The new track plays unheard for those beats and reaches the end of
        // its intro, 32 beats in, on the cut.
        XCTAssertEqual(plan.incomingStart, 12, accuracy: 1e-9)
        XCTAssertTrue(plan.matchesTempo)

        // It works without matching tempos too.
        let apart = TransitionPlanner.plan(outgoing: side(), incoming: side(bpm: 140), style: .rollDrop)
        XCTAssertEqual(apart.style, .rollDrop)
        XCTAssertFalse(apart.matchesTempo)
        XCTAssertEqual(apart.incomingStart, 12, accuracy: 1e-9)

        // A start point chosen by the user is where the new track lands.
        let cued = TransitionPlanner.plan(outgoing: side(), incoming: side(cue: 30), style: .rollDrop)
        XCTAssertEqual(cued.incomingStart, 26, accuracy: 1e-9)

        // Under a time limit the cut comes early, still on a phrase.
        let early = TransitionPlanner.plan(outgoing: side(), incoming: side(), leaveBy: 60, style: .rollDrop)
        XCTAssertEqual(early.startTime, 52, accuracy: 1e-9)

        // No grid to cut on: a fade.
        let unknown = MixSide(duration: 100, bpm: nil, key: nil, structure: nil)
        XCTAssertEqual(TransitionPlanner.plan(outgoing: unknown, incoming: side(), style: .rollDrop).style, .filterFade)

        let building = TransitionPlanner.controls(style: .rollDrop, progress: 0.6)
        XCTAssertEqual(building.crossfade, 0)
        XCTAssertEqual(building.outgoingRoll, 0.5)
        XCTAssertGreaterThan(building.outgoingFilter, 0.3)
        XCTAssertNil(TransitionPlanner.controls(style: .rollDrop, progress: 0.2).outgoingRoll)
        XCTAssertEqual(TransitionPlanner.controls(style: .rollDrop, progress: 0.9).outgoingRoll, 0.125)
        let landed = TransitionPlanner.controls(style: .rollDrop, progress: 1)
        XCTAssertEqual(landed.crossfade, 1)
        XCTAssertNil(landed.outgoingRoll)
    }

    func testAnEchoOutCutsHalfWay() {
        let plan = TransitionPlanner.plan(outgoing: side(), incoming: side(), style: .echoOut)
        XCTAssertEqual(plan.style, .echoOut)
        XCTAssertEqual(plan.lengthBeats, 8)
        // Four beats before the phrase, four of echoes after it.
        XCTAssertEqual(plan.startTime, 94, accuracy: 1e-9)
        XCTAssertEqual(plan.incomingStart, 14, accuracy: 1e-9)

        let before = TransitionPlanner.controls(style: .echoOut, progress: 0.1)
        XCTAssertEqual(before.crossfade, 0)
        XCTAssertNil(before.outgoingEcho)
        XCTAssertNotNil(TransitionPlanner.controls(style: .echoOut, progress: 0.4).outgoingEcho)
        let after = TransitionPlanner.controls(style: .echoOut, progress: 0.5)
        XCTAssertEqual(after.crossfade, 0.75, accuracy: 1e-9)
        XCTAssertEqual(after.outgoingLow, -1)
        XCTAssertEqual(after.outgoingMid, -1)
        XCTAssertEqual(after.outgoingHigh, -1)
        XCTAssertEqual(after.outgoingEcho, 0.7)
        XCTAssertEqual(TransitionPlanner.controls(style: .echoOut, progress: 1).crossfade, 1, accuracy: 1e-9)
    }

    func testTheDirectorSuitsTheTechniqueToTheTracks() {
        let c = MusicalKey(tonic: 0, isMinor: false)
        let fSharp = MusicalKey(tonic: 6, isMinor: false)
        // Nothing against a blend: a blend.
        XCTAssertEqual(MixDirector.choose(outgoing: side(), incoming: side()), .bassSwap)
        XCTAssertEqual(MixDirector.choose(outgoing: side(stems: true), incoming: side(stems: true)), .stemSwap)
        // Keys that fight: the tracks do not overlap.
        XCTAssertEqual(MixDirector.choose(outgoing: side(key: c), incoming: side(key: fSharp)), .rollDrop)
        // Tempos too far apart: a cut rather than a fade.
        XCTAssertEqual(MixDirector.choose(outgoing: side(), incoming: side(bpm: 140)), .rollDrop)
        // Nothing to cut on.
        let unknown = MixSide(duration: 100, bpm: nil, key: nil, structure: nil)
        XCTAssertEqual(MixDirector.choose(outgoing: unknown, incoming: side()), .filterFade)
    }

    func testTheDirectorDoesNotRepeatItself() {
        var recent: [MixPlan.Style] = []
        for _ in 0..<12 {
            let next = MixDirector.choose(outgoing: side(), incoming: side(), recent: recent)
            XCTAssertNotEqual(next, recent.last)
            XCTAssertNotEqual(next, .filterFade)
            recent.append(next)
        }
        XCTAssertEqual(Array(recent.prefix(2)), [.bassSwap, .filterSweep])
        XCTAssertTrue(recent.contains(.rollDrop))
        XCTAssertGreaterThanOrEqual(Set(recent).count, 3)

        // The classic plan is still what comes out when no technique is asked for.
        XCTAssertEqual(TransitionPlanner.plan(outgoing: side(), incoming: side()).style, .bassSwap)
    }

    func testClashingKeysGetAShortBlendUnlessStemsKeepMelodiesApart() {
        let c = MusicalKey(tonic: 0, isMinor: false)
        let fSharp = MusicalKey(tonic: 6, isMinor: false)
        let plan = TransitionPlanner.plan(outgoing: side(key: c), incoming: side(key: fSharp))
        XCTAssertEqual(plan.style, .bassSwap)
        XCTAssertEqual(plan.lengthBeats, 16)
        XCTAssertEqual(plan.startTime, 96, accuracy: 1e-9)
        // The new track starts half way through its intro, to end it with the mix.
        XCTAssertEqual(plan.incomingStart, 8, accuracy: 1e-9)

        let stems = TransitionPlanner.plan(
            outgoing: side(key: c, stems: true), incoming: side(key: fSharp, stems: true)
        )
        XCTAssertEqual(stems.style, .stemSwap)
        XCTAssertEqual(stems.lengthBeats, 32)
    }

    func testFadesWhenTemposAreTooFarApart() {
        let plan = TransitionPlanner.plan(outgoing: side(), incoming: side(bpm: 140), fadeSeconds: 8)
        XCTAssertEqual(plan.style, .filterFade)
        XCTAssertFalse(plan.matchesTempo)
        XCTAssertEqual(plan.lengthSeconds, 8, accuracy: 1e-9)
        XCTAssertEqual(plan.startTime, 104, accuracy: 1e-9) // on a phrase
        XCTAssertEqual(plan.lengthBeats, 0)

        // Half or double time counts as the same tempo.
        XCTAssertEqual(TransitionPlanner.plan(outgoing: side(), incoming: side(bpm: 60)).style, .bassSwap)
        // No beat grid at all.
        let unknown = MixSide(duration: 100, bpm: nil, key: nil, structure: nil)
        let fade = TransitionPlanner.plan(outgoing: unknown, incoming: side(), fadeSeconds: 8)
        XCTAssertEqual(fade.style, .filterFade)
        XCTAssertEqual(fade.startTime, 92, accuracy: 1e-9)
    }

    func testControlsThroughABassSwap() {
        let start = TransitionPlanner.controls(style: .bassSwap, progress: 0)
        XCTAssertEqual(start.crossfade, 0, accuracy: 1e-9)
        XCTAssertEqual(start.incomingLow, -1)
        XCTAssertEqual(start.outgoingLow, 0)

        let before = TransitionPlanner.controls(style: .bassSwap, progress: 0.49)
        XCTAssertEqual(before.crossfade, 0.5, accuracy: 1e-9)
        XCTAssertEqual(before.incomingLow, -1)

        let after = TransitionPlanner.controls(style: .bassSwap, progress: 0.6)
        XCTAssertEqual(after.incomingLow, 0)
        XCTAssertEqual(after.outgoingLow, -1)
        XCTAssertEqual(after.incomingBass, 1) // stems untouched

        let end = TransitionPlanner.controls(style: .bassSwap, progress: 1)
        XCTAssertEqual(end.crossfade, 1, accuracy: 1e-9)
        XCTAssertEqual(end.outgoingHigh, -0.5, accuracy: 1e-6)
    }

    func testOtherStyles() {
        let stemsStart = TransitionPlanner.controls(style: .stemSwap, progress: 0.2)
        XCTAssertEqual([stemsStart.incomingBass, stemsStart.incomingVocals, stemsStart.incomingOther], [0, 0, 0])
        XCTAssertEqual([stemsStart.outgoingBass, stemsStart.outgoingVocals, stemsStart.outgoingOther], [1, 1, 1])
        let stemsEnd = TransitionPlanner.controls(style: .stemSwap, progress: 0.8)
        XCTAssertEqual([stemsEnd.incomingBass, stemsEnd.incomingVocals, stemsEnd.incomingOther], [1, 1, 1])
        XCTAssertEqual([stemsEnd.outgoingBass, stemsEnd.outgoingVocals, stemsEnd.outgoingOther], [0, 0, 0])

        // Layer by layer: never two voices, never two full bass lines, and
        // the rest of the music is already crossing when the bass swaps.
        for step in 0...100 {
            let controls = TransitionPlanner.controls(style: .stemSwap, progress: Double(step) / 100)
            XCTAssertEqual(min(controls.incomingVocals, controls.outgoingVocals), 0, "voices at \(step)")
            XCTAssertLessThanOrEqual(controls.incomingBass + controls.outgoingBass, 1.0001, "bass at \(step)")
        }
        let middle = TransitionPlanner.controls(style: .stemSwap, progress: 0.45)
        XCTAssertGreaterThan(middle.incomingOther, 0.3)
        XCTAssertEqual(middle.outgoingBass, 1)

        let fade = TransitionPlanner.controls(style: .filterFade, progress: 0.5)
        XCTAssertEqual(fade.crossfade, 0.5, accuracy: 1e-9)
        XCTAssertEqual(fade.outgoingFilter, 0.375, accuracy: 1e-6)
        XCTAssertEqual(fade.outgoingLow, 0)
        // Out of range is clamped.
        XCTAssertEqual(TransitionPlanner.controls(style: .filterFade, progress: 3).crossfade, 1, accuracy: 1e-9)
    }
}
