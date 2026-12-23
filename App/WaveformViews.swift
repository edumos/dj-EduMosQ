import Analysis
import AudioEngine
import SwiftUI

/// Drawing shared by the two waveform views. Bars are coloured by frequency
/// band and layered: bass at the back, treble in front.
enum WaveformRenderer {
    static let lowColor = Color(red: 0.16, green: 0.36, blue: 1.0)
    static let midColor = Color(red: 1.0, green: 0.62, blue: 0.12)
    static let highColor = Color(white: 0.96)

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

    static func drawMarker(_ context: inout GraphicsContext, size: CGSize, x: Double, color: Color, width: Double = 2) {
        guard x >= -width, x <= Double(size.width) + width else { return }
        context.fill(
            Path(CGRect(x: x - width / 2, y: 0, width: width, height: Double(size.height))),
            with: .color(color)
        )
    }
}

/// Zoomed waveform that scrolls under a fixed playhead in the centre, with the
/// beat grid on top. Drag sideways to move through the track.
struct ScrollingWaveform: View {
    let deck: Deck

    private let secondsVisible = 8.0
    @State private var dragStart: TimeInterval?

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
                        WaveformRenderer.drawMarker(&context, size: size, x: xOf(cuePoint), color: .orange)
                    }
                    WaveformRenderer.drawMarker(&context, size: size, x: Double(size.width) / 2, color: .red)
                }
            }
            .background(Color(white: 0.05))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { gesture in
                        guard deck.hasTrack, proxy.size.width > 0 else { return }
                        let start = dragStart ?? deck.livePosition()
                        dragStart = start
                        let seconds = Double(gesture.translation.width / proxy.size.width) * secondsVisible
                        deck.seek(to: start - seconds)
                    }
                    .onEnded { _ in dragStart = nil }
            )
        }
        .accessibilityHidden(true) // the overview below carries the position for VoiceOver
    }
}

/// The whole track at a glance. Touch or drag anywhere to jump there.
struct WaveformOverview: View {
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
                if let cueFraction {
                    WaveformRenderer.drawMarker(&context, size: size, x: width * cueFraction, color: .orange)
                    WaveformRenderer.drawMarker(&context, size: size, x: width * played, color: .white)
                }
            }
            .background(Color(white: 0.14))
            .clipShape(RoundedRectangle(cornerRadius: 6))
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
