import SwiftUI

/// Rotary control. Drag up or down to turn; double-tap to reset.
struct Knob: View {
    let label: String
    @Binding var value: Float
    var range: ClosedRange<Float> = -1...1
    var defaultValue: Float = 0
    var tint: Color = Neon.ice

    @State private var dragStart: Float?

    private var span: Float { range.upperBound - range.lowerBound }
    private var normalized: Double { Double((value - range.lowerBound) / span) }
    /// Where the lit arc starts: the centre on a control that goes both ways.
    private var origin: Double { range.lowerBound < 0 ? 0.5 : 0 }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(Neon.groove, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .padding(2)
                // Lit from where the control rests to where it is now.
                Circle()
                    .trim(from: min(origin, normalized) * 0.75, to: max(origin, normalized) * 0.75)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .padding(2)
                    .neonGlow(tint, radius: 4)
                Circle()
                    .fill(RadialGradient(
                        colors: [Color(white: 0.27), Color(white: 0.06)],
                        center: UnitPoint(x: 0.35, y: 0.28), startRadius: 1, endRadius: 26
                    ))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                    .padding(7)
                Capsule()
                    .fill(tint)
                    .frame(width: 3, height: 9)
                    .offset(y: -9)
                    .rotationEffect(.degrees(-135 + 270 * normalized))
            }
            .frame(width: 46, height: 46)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let start = dragStart ?? value
                        dragStart = start
                        let moved = start - Float(gesture.translation.height) / 160 * span
                        value = min(max(moved, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = defaultValue })

            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((normalized * 100).rounded())) por ciento")
        .accessibilityAdjustableAction { direction in
            let step = span / 20
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
    }
}
