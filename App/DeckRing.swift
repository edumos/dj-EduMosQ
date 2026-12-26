import Analysis
import AudioEngine
import SwiftUI

/// The centre of a deck: a dial that shows the whole track and where the
/// music is in it, and that turns like a record under the finger. From the
/// outside in: the sound around the playhead, the track's sections with the
/// playhead needle and cue marks, the four beats of the bar, the 32 beats of
/// the phrase, and a mark that turns with the record.
struct DeckRing: View {
    let deck: Deck
    let tint: Color

    @State private var structure: TrackStructure?
    @State private var lastAngle: Double?
    @GestureState private var isTouching = false

    /// Seconds of music under one full turn, as on a record at 33⅓ rpm.
    static let secondsPerTurn = 1.8
    private static let rayCount = 72

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                dial.frame(width: side, height: side)
                corners
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .task(id: trackIdentity) { structure = Self.structure(of: deck) }
    }

    /// Changes whenever another track, or its analysis, arrives on the deck.
    private var trackIdentity: String {
        "\(deck.title ?? "")#\(deck.duration)#\(deck.analysis?.bpm ?? 0)#\(deck.waveform?.columnCount ?? 0)"
    }

    private static func structure(of deck: Deck) -> TrackStructure? {
        guard let waveform = deck.waveform, let analysis = deck.analysis else { return nil }
        return TrackStructure.analyse(waveform: waveform, analysis: analysis, duration: deck.duration)
    }

    // MARK: - Dial

    private var dial: some View {
        GeometryReader { proxy in
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !deck.isPlaying)) { _ in
                    // Read here, on the main actor; the canvas only gets plain values.
                    let state = snapshot()
                    Canvas { context, size in
                        RingRenderer.draw(&context, size: size, state: state)
                    }
                }
                readout(side: proxy.size.width)
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, touching, _ in touching = true }
                    .onChanged { gesture in
                        guard deck.hasTrack else { return }
                        let angle = atan2(
                            Double(gesture.location.y - proxy.size.height / 2),
                            Double(gesture.location.x - proxy.size.width / 2)
                        )
                        guard let previous = lastAngle else {
                            lastAngle = angle
                            deck.beginScratch()
                            return
                        }
                        var turned = angle - previous
                        if turned > Double.pi { turned -= 2 * Double.pi }
                        if turned < -Double.pi { turned += 2 * Double.pi }
                        lastAngle = angle
                        // Turning clockwise moves the track forwards.
                        deck.scratch(by: turned / (2 * Double.pi) * Self.secondsPerTurn)
                    }
            )
            // Also fires when the system cancels the touch, unlike onEnded.
            .onChange(of: isTouching) { _, touching in
                if !touching {
                    lastAngle = nil
                    deck.endScratch()
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Plato del deck \(deck.name)")
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: deck.seek(to: deck.position + 5)
            case .decrement: deck.seek(to: deck.position - 5)
            @unknown default: break
            }
        }
    }

    private var accessibilityValue: String {
        guard deck.hasTrack else { return String(localized: "sin pista") }
        let tempo = deck.bpm.map { String(localized: "\(String(format: "%.0f", $0)) pulsos por minuto, ") } ?? ""
        return tempo + String(localized: "quedan \(Int(max(deck.duration - deck.position, 0))) segundos")
    }

    private func readout(side: CGFloat) -> some View {
        VStack(spacing: side * 0.01) {
            Text("BPM").hudLabel()
            Text(deck.bpm.map { String(format: "%.1f", $0) } ?? "--.-")
                .font(.system(size: max(side * 0.135, 18), weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .neonGlow(tint, radius: 8)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(deck.hasTrack ? "-" + Self.clock(max(deck.duration - deck.position, 0)) : String(localized: "SIN PISTA"))
                .font(.system(size: max(side * 0.05, 11), weight: .medium, design: .monospaced))
                .foregroundStyle(tint)
        }
        .frame(width: side * 0.8)
        .allowsHitTesting(false)
    }

    /// Everything the canvas draws, as plain values.
    private func snapshot() -> RingState {
        // `position` keeps the dial moving while the deck is paused and
        // being turned; `livePosition` is smoother while it plays.
        let position = deck.isPlaying ? deck.livePosition() : deck.position
        let duration = deck.duration

        var rays = [Double](repeating: 0, count: Self.rayCount)
        if let waveform = deck.waveform, waveform.columnCount > 0 {
            let column = Int(position * waveform.columnsPerSecond)
            for index in 0..<Self.rayCount {
                let at = column + (index - Self.rayCount / 2) * 2
                guard at >= 0, at < waveform.columnCount else { continue }
                rays[index] = (0.5 * Double(waveform.low[at]) + 0.3 * Double(waveform.mid[at])
                    + 0.2 * Double(waveform.high[at])) / 255
            }
        }

        var sections: [RingState.Section] = []
        if let structure, structure.totalBeats > 0, duration > 0 {
            for section in structure.sections {
                let start = structure.time(ofBeat: Double(section.startBeat)) / duration
                let end = structure.time(ofBeat: Double(section.startBeat + section.beats)) / duration
                let weight: Double
                switch section.kind {
                case .peak: weight = 0.95
                case .build: weight = 0.6
                case .breakdown: weight = 0.42
                case .intro, .outro: weight = 0.28
                }
                sections.append(RingState.Section(start: min(max(start, 0), 1), end: min(max(end, 0), 1), weight: weight))
            }
        }

        var marks: [RingState.Mark] = []
        if duration > 0 {
            for (pad, time) in deck.hotCues.enumerated() {
                guard let time else { continue }
                marks.append(RingState.Mark(fraction: time / duration, color: WaveformRenderer.hotCueColor(pad)))
            }
            if deck.cuePoint > 0 {
                marks.append(RingState.Mark(fraction: deck.cuePoint / duration, color: Neon.amber))
            }
        }

        return RingState(
            tint: tint, isPlaying: deck.isPlaying, hasTrack: deck.hasTrack,
            position: position, duration: duration,
            beatInterval: deck.analysis?.beatInterval, firstBeat: deck.analysis?.firstBeatOffset ?? 0,
            phraseOffset: structure?.phraseOffset ?? 0,
            sections: sections, marks: marks, rays: rays,
            level: Double(min(max(deck.peakLeft, deck.peakRight), 1))
        )
    }

    // MARK: - Readouts in the corners

    private var corners: some View {
        ZStack {
            corner(String(localized: "TONO"), deck.analysis?.key?.camelot ?? "--", .topLeading, large: true)
            corner(String(localized: "TEMPO"), String(format: "%+.1f %%", deck.tempoPercent), .topTrailing)
            corner(String(localized: "SECCIÓN"), sectionName, .bottomLeading)
            corner(String(localized: "ENERGÍA"), structure.map { "\(Int(($0.energy * 100).rounded()))" } ?? "--", .bottomTrailing)
        }
        .allowsHitTesting(false)
    }

    private func corner(_ label: String, _ value: String, _ alignment: Alignment, large: Bool = false) -> some View {
        let trailing = alignment == .topTrailing || alignment == .bottomTrailing
        return VStack(alignment: trailing ? .trailing : .leading, spacing: 1) {
            Text(label).hudLabel()
            Text(value)
                .font(.system(size: large ? 22 : 15, weight: large ? .bold : .semibold, design: .monospaced))
                .foregroundStyle(large ? tint : Neon.ice)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .accessibilityElement(children: .combine)
    }

    /// The part of the track that is sounding.
    private var sectionName: String {
        guard let structure, deck.hasTrack else { return "--" }
        let beat = (deck.position - structure.firstBeat) / structure.beatInterval
        let current = structure.sections.last { Double($0.startBeat) <= beat } ?? structure.sections.first
        switch current?.kind {
        case .intro: return String(localized: "INTRO")
        case .build: return String(localized: "SUBIDA")
        case .peak: return String(localized: "PLENA")
        case .breakdown: return String(localized: "BAJÓN")
        case .outro: return String(localized: "OUTRO")
        case nil: return "--"
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// What the dial shows at one instant.
struct RingState {
    struct Section {
        /// Fractions of the track, 0…1.
        var start: Double
        var end: Double
        /// How bright to draw it: the fuller the music, the brighter.
        var weight: Double
    }

    struct Mark {
        var fraction: Double
        var color: Color
    }

    var tint: Color
    var isPlaying: Bool
    var hasTrack: Bool
    var position: TimeInterval
    var duration: TimeInterval
    var beatInterval: TimeInterval?
    var firstBeat: TimeInterval
    var phraseOffset: Int
    var sections: [Section]
    var marks: [Mark]
    /// Level of the sound around the playhead, 0…1 each.
    var rays: [Double]
    /// Level of the deck right now, 0…1.
    var level: Double
}

enum RingRenderer {
    static func draw(_ context: inout GraphicsContext, size: CGSize, state: RingState) {
        let radius = min(size.width, size.height) / 2
        guard radius > 24 else { return }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let tint = state.tint
        let progress = state.duration > 0 ? min(max(state.position / state.duration, 0), 1) : 0

        // Everything lit throws a little light around it.
        var glow = context
        glow.addFilter(.shadow(color: tint.opacity(0.55), radius: radius * 0.035))

        // The sound around the playhead, as rays.
        var rays = Path()
        let count = max(state.rays.count, 1)
        let lift = 0.65 + 0.35 * state.level
        for (index, level) in state.rays.enumerated() {
            let angle = Double(index) / Double(count) * 2 * Double.pi - Double.pi / 2
            let inner = radius * 0.875
            let outer = inner + radius * CGFloat(0.012 + 0.105 * level * lift)
            rays.move(to: point(center, inner, angle))
            rays.addLine(to: point(center, outer, angle))
        }
        glow.stroke(
            rays, with: .color(tint.opacity(state.isPlaying ? 0.85 : 0.4)),
            lineWidth: max(radius * 0.016, 1.5)
        )
        context.stroke(circle(center, radius * 0.853), with: .color(tint.opacity(0.4)), lineWidth: 1)

        // The track: its sections, what has played, cue marks and the needle.
        let trackRadius = radius * 0.776
        let trackWidth = radius * 0.048
        if state.sections.isEmpty {
            context.stroke(circle(center, trackRadius), with: .color(Neon.groove), lineWidth: trackWidth)
            if progress > 0 {
                glow.stroke(arc(center, trackRadius, from: 0, to: progress), with: .color(tint), lineWidth: trackWidth)
            }
        } else {
            for section in state.sections where section.end - section.start > 0.006 {
                glow.stroke(
                    arc(center, trackRadius, from: section.start + 0.002, to: section.end - 0.002),
                    with: .color(tint.opacity(section.weight)), lineWidth: trackWidth
                )
            }
            if progress > 0 {
                context.stroke(
                    arc(center, trackRadius, from: 0, to: progress),
                    with: .color(.black.opacity(0.5)), lineWidth: trackWidth + 1
                )
            }
        }
        for mark in state.marks {
            let angle = min(max(mark.fraction, 0), 1) * 2 * Double.pi - Double.pi / 2
            var tick = Path()
            tick.move(to: point(center, radius * 0.812, angle))
            tick.addLine(to: point(center, radius * 0.85, angle))
            context.stroke(tick, with: .color(mark.color), lineWidth: max(radius * 0.014, 2))
        }
        if state.hasTrack {
            let angle = progress * 2 * Double.pi - Double.pi / 2
            var needle = Path()
            needle.move(to: point(center, radius * 0.725, angle))
            needle.addLine(to: point(center, radius * 0.87, angle))
            glow.stroke(needle, with: .color(.white), lineWidth: max(radius * 0.018, 2.5))
        }

        // Where the music is in the bar and in the phrase.
        var beatInBar = -1
        var beatInPhrase = -1
        var sinceBeat = 0.0
        if let interval = state.beatInterval, interval > 0.05, state.hasTrack {
            let beats = (state.position - state.firstBeat) / interval - Double(state.phraseOffset)
            if beats >= 0 {
                let whole = Int(beats.rounded(.down))
                beatInBar = whole % 4
                beatInPhrase = whole % 32
                sinceBeat = beats - Double(whole)
            }
        }

        let barRadius = radius * 0.682
        let barWidth = radius * 0.047
        for beat in 0..<4 {
            let segment = arc(center, barRadius, from: Double(beat) / 4 + 0.007, to: Double(beat + 1) / 4 - 0.007)
            if beat == beatInBar {
                // Flashes on the beat and fades until the next one.
                let fade = state.isPlaying ? (1 - sinceBeat) * (1 - sinceBeat) : 1
                glow.stroke(segment, with: .color(.white.opacity(0.4 + 0.6 * fade)), lineWidth: barWidth)
            } else {
                context.stroke(segment, with: .color(Neon.groove), lineWidth: barWidth)
            }
        }

        let phraseRadius = radius * 0.594
        var sounded = Path()
        var ahead = Path()
        for beat in 0..<32 {
            let tick = arc(center, phraseRadius, from: Double(beat) / 32 + 0.004, to: Double(beat + 1) / 32 - 0.004)
            if beat <= beatInPhrase {
                sounded.addPath(tick)
            } else {
                ahead.addPath(tick)
            }
        }
        context.stroke(ahead, with: .color(Neon.groove), lineWidth: radius * 0.035)
        glow.stroke(sounded, with: .color(Neon.lime), lineWidth: radius * 0.035)

        // A mark that turns with the record.
        let spinRadius = radius * 0.506
        var spun = context
        spun.translateBy(x: center.x, y: center.y)
        spun.rotate(by: .radians(state.position / DeckRing.secondsPerTurn * 2 * Double.pi))
        spun.stroke(
            circle(.zero, spinRadius), with: .color(tint.opacity(0.75)),
            style: StrokeStyle(
                lineWidth: 2,
                dash: [spinRadius * 0.6, spinRadius * 0.28, spinRadius * 0.1, spinRadius * 0.28]
            )
        )
        context.stroke(circle(center, radius * 0.447), with: .color(tint.opacity(0.25)), lineWidth: 1)
    }

    private static func point(_ center: CGPoint, _ radius: CGFloat, _ angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    /// Part of a circle between two fractions of a turn, starting at the top
    /// and going clockwise.
    private static func arc(_ center: CGPoint, _ radius: CGFloat, from: Double, to: Double) -> Path {
        var path = Path()
        path.addArc(
            center: center, radius: radius,
            startAngle: .degrees(-90 + 360 * from), endAngle: .degrees(-90 + 360 * to),
            clockwise: false
        )
        return path
    }
}
