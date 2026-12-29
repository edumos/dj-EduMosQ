import Analysis
import AudioEngine
import SwiftUI

/// Drawing shared by the two waveform views. Bars are coloured by frequency
/// band and layered: bass at the back, treble in front.
enum WaveformRenderer {
    static let lowColor = Color(red: 0.3, green: 0.24, blue: 1.0)
    static let midColor = Color(red: 1.0, green: 0.2, blue: 0.75)
    static let highColor = Color(red: 0.78, green: 1.0, blue: 1.0)

    /// Draws columns `range` of `waveform`, mirrored around the vertical centre.
    /// `x` maps a column index to its left edge.
    static func drawBars(
        _ context: inout GraphicsContext, size: CGSize, waveform: WaveformData,
        range: ClosedRange<Int>, columnWidth: Double, x: (Int) -> Double
    ) {
        let half = Double(size.height) / 2
        var low = Path(), mid = Path(), high = Path()
        for column in range {
            let left = x(column)
            add(&low, left: left, width: columnWidth, level: waveform.low[column], half: half)
            add(&mid, left: left, width: columnWidth, level: waveform.mid[column], half: half)
            add(&high, left: left, width: columnWidth, level: waveform.high[column], half: half)
        }
        context.fill(low, with: .color(lowColor))
        context.fill(mid, with: .color(midColor))
        context.fill(high, with: .color(highColor))
    }

    private static func add(_ path: inout Path, left: Double, width: Double, level: UInt8, half: Double) {
        guard level > 0 else { return }
        // Square root lifts quiet passages so they stay visible.
        let height = (Double(level) / 255).squareRoot() * half
        path.addRect(CGRect(x: left, y: half - height, width: width, height: height * 2))
    }

    /// Colours of the eight hot cue pads.
    static let hotCueColors: [Color] = [
        Color(red: 1.0, green: 0.27, blue: 0.27), Color(red: 1.0, green: 0.6, blue: 0.1),
        Color(red: 1.0, green: 0.87, blue: 0.2), Color(red: 0.35, green: 0.85, blue: 0.35),
        Color(red: 0.2, green: 0.85, blue: 0.85), Color(red: 0.3, green: 0.55, blue: 1.0),
        Color(red: 0.7, green: 0.45, blue: 1.0), Color(red: 1.0, green: 0.45, blue: 0.8),
    ]
    static var loopColor: Color { Neon.lime }

    static func hotCueColor(_ pad: Int) -> Color {
        hotCueColors[pad % hotCueColors.count]
    }

    /// Shades the span between two x positions, e.g. a loop.
    static func drawRegion(_ context: inout GraphicsContext, size: CGSize, from: Double, to: Double, color: Color) {
        let left = max(from, 0), right = min(to, Double(size.width))
        guard right > left else { return }
        context.fill(
            Path(CGRect(x: left, y: 0, width: right - left, height: Double(size.height))),
            with: .color(color.opacity(0.22))
        )
        drawMarker(&context, size: size, x: from, color: color)
        drawMarker(&context, size: size, x: to, color: color)
    }

    static func drawMarker(_ context: inout GraphicsContext, size: CGSize, x: Double, color: Color, width: Double = 2) {
        guard x >= -width, x <= Double(size.width) + width else { return }
        context.fill(
            Path(CGRect(x: x - width / 2, y: 0, width: width, height: Double(size.height))),
            with: .color(color)
        )
    }
}

/// Zoomed waveform that scrolls under a fixed playhead in the centre, with the
/// beat grid, loop and hot cues on top. It is also the scratch surface:
/// touching it holds the track like a hand on a record, and dragging moves it.
struct ScrollingWaveform: View {
    let deck: Deck

    private let secondsVisible = 8.0
    @State private var lastTranslation: CGFloat?
    @GestureState private var isTouching = false

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation) { _ in
                // Read here, on the main actor; the canvas only gets plain values.
                let position = deck.livePosition()
                let waveform = deck.waveform
                let beatInterval = deck.analysis?.beatInterval
                let firstBeat = deck.analysis?.firstBeatOffset ?? 0
                let cuePoint = deck.cuePoint
                let duration = deck.duration
                let visible = secondsVisible
                let loopRange = deck.loopRange
                let loopInPoint = deck.loopInPoint
                let hotCues = deck.hotCues
                let slipPosition = deck.liveSlipPosition()

                Canvas { context, size in
                    let pointsPerSecond = Double(size.width) / visible
                    let start = position - visible / 2
                    let xOf = { (time: Double) in (time - start) * pointsPerSecond }

                    if let waveform, waveform.columnCount > 0 {
                        let rate = waveform.columnsPerSecond
                        let first = max(0, Int((start * rate).rounded(.down)))
                        let last = min(waveform.columnCount - 1, Int(((start + visible) * rate).rounded(.up)))
                        if first <= last {
                            WaveformRenderer.drawBars(
                                &context, size: size, waveform: waveform, range: first...last,
                                columnWidth: max(pointsPerSecond / rate, 1),
                                x: { xOf(Double($0) / rate) }
                            )
                        }
                    }

                    if let loopRange {
                        WaveformRenderer.drawRegion(
                            &context, size: size, from: xOf(loopRange.lowerBound),
                            to: xOf(loopRange.upperBound), color: WaveformRenderer.loopColor
                        )
                    } else if let loopInPoint {
                        WaveformRenderer.drawMarker(
                            &context, size: size, x: xOf(loopInPoint), color: WaveformRenderer.loopColor
                        )
                    }

                    if let beatInterval, beatInterval > 0.05 {
                        var beat = ((max(start, 0) - firstBeat) / beatInterval).rounded(.up)
                        while true {
                            let time = firstBeat + beat * beatInterval
                            if time > min(start + visible, duration) { break }
                            WaveformRenderer.drawMarker(
                                &context, size: size, x: xOf(time), color: .white.opacity(0.35), width: 1
                            )
                            beat += 1
                        }
                    }

                    if duration > 0 {
                        WaveformRenderer.drawMarker(&context, size: size, x: xOf(cuePoint), color: Neon.amber)
                    }
                    for (pad, time) in hotCues.enumerated() {
                        guard let time else { continue }
                        WaveformRenderer.drawMarker(
                            &context, size: size, x: xOf(time), color: WaveformRenderer.hotCueColor(pad), width: 3
                        )
                    }
                    if let slipPosition {
                        // Where playback continues once the loop or scratch ends.
                        WaveformRenderer.drawMarker(
                            &context, size: size, x: xOf(slipPosition), color: .white.opacity(0.7)
                        )
                    }
                    // The playhead, with a halo so it reads over any colour.
                    WaveformRenderer.drawMarker(
                        &context, size: size, x: Double(size.width) / 2, color: .white.opacity(0.25), width: 8
                    )
                    WaveformRenderer.drawMarker(&context, size: size, x: Double(size.width) / 2, color: .white)
                }
            }
            // The track fades in from the right and out to the left.
            .mask(LinearGradient(
                stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                    .init(color: .black, location: 0.9), .init(color: .clear, location: 1),
                ],
                startPoint: .leading, endPoint: .trailing
            ))
            .background(Neon.well)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, touching, _ in touching = true }
                    .onChanged { gesture in
                        guard deck.hasTrack, proxy.size.width > 0 else { return }
                        if lastTranslation == nil { deck.beginScratch() }
                        let moved = gesture.translation.width - (lastTranslation ?? 0)
                        lastTranslation = gesture.translation.width
                        // Dragging the picture left moves the track forwards.
                        deck.scratch(by: -Double(moved / proxy.size.width) * secondsVisible)
                    }
            )
            // Also fires when the system cancels the touch, unlike onEnded.
            .onChange(of: isTouching) { _, touching in
                if !touching {
                    lastTranslation = nil
                    deck.endScratch()
                }
            }
        }
        .accessibilityHidden(true) // the overview below carries the position for VoiceOver
    }
}

/// The whole track at a glance. Touch or drag anywhere to jump there.
struct WaveformOverview: View {
    @Environment(TransitionAssistant.self) private var assistant
    let deck: Deck
    let tint: Color

    private var progress: Double {
        deck.duration > 0 ? min(deck.position / deck.duration, 1) : 0
    }

    var body: some View {
        GeometryReader { proxy in
            let overview = deck.overview
            let played = self.progress
            let cueFraction = deck.duration > 0 ? deck.cuePoint / deck.duration : nil
            let fallbackColor = self.tint
            let duration = deck.duration
            let loopRange = deck.loopRange
            let hotCues = deck.hotCues
            // Entry points suggested by the transition assistant, on the
            // deck that is playing.
            let entry = assistant.markers?.deck == deck.index ? assistant.markers : nil

            Canvas { context, size in
                let width = Double(size.width)
                if let overview, overview.columnCount > 0 {
                    let columnWidth = width / Double(overview.columnCount)
                    WaveformRenderer.drawBars(
                        &context, size: size, waveform: overview, range: 0...(overview.columnCount - 1),
                        columnWidth: max(columnWidth, 1), x: { Double($0) * columnWidth }
                    )
                    // Dim what has already played.
                    context.fill(
                        Path(CGRect(x: 0, y: 0, width: width * played, height: Double(size.height))),
                        with: .color(.black.opacity(0.55))
                    )
                } else {
                    context.fill(
                        Path(CGRect(x: 0, y: 0, width: width * played, height: Double(size.height))),
                        with: .color(fallbackColor.opacity(0.45))
                    )
                }
                if duration > 0 {
                    if let loopRange {
                        WaveformRenderer.drawRegion(
                            &context, size: size, from: width * loopRange.lowerBound / duration,
                            to: width * loopRange.upperBound / duration, color: WaveformRenderer.loopColor
                        )
                    }
                    for (pad, time) in hotCues.enumerated() {
                        guard let time else { continue }
                        WaveformRenderer.drawMarker(
                            &context, size: size, x: width * time / duration,
                            color: WaveformRenderer.hotCueColor(pad)
                        )
                    }
                    if let last = entry?.lastEntry {
                        // From here on there is no whole phrase left to mix over.
                        WaveformRenderer.drawRegion(
                            &context, size: size, from: width * last / duration, to: width, color: Neon.red
                        )
                    }
                    if let next = entry?.nextPhrase {
                        WaveformRenderer.drawMarker(
                            &context, size: size, x: width * next / duration, color: Neon.lime, width: 3
                        )
                    }
                }
                if let cueFraction {
                    WaveformRenderer.drawMarker(&context, size: size, x: width * cueFraction, color: Neon.amber)
                    WaveformRenderer.drawMarker(&context, size: size, x: width * played, color: .white)
                }
            }
            .background(Neon.well)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { gesture in
                    guard deck.hasTrack, proxy.size.width > 0 else { return }
                    let fraction = min(max(gesture.location.x / proxy.size.width, 0), 1)
                    deck.seek(to: Double(fraction) * deck.duration)
                }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Posición, deck \(deck.name)")
        .accessibilityValue("\(Int((progress * 100).rounded())) por ciento")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: deck.seek(to: deck.position + 5)
            case .decrement: deck.seek(to: deck.position - 5)
            @unknown default: break
            }
        }
    }
}
