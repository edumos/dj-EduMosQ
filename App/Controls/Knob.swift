import SwiftUI

/// Rotary control. Drag up or down to turn; double-tap to reset.
struct Knob: View {
    let label: String
    @Binding var value: Float
    var range: ClosedRange<Float> = -1...1
    var defaultValue: Float = 0
    var tint: Color = .white

    @State private var dragStart: Float?

    private var span: Float { range.upperBound - range.lowerBound }
    private var normalized: Double { Double((value - range.lowerBound) / span) }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().fill(Color(white: 0.16))
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(Color(white: 0.34), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .padding(2)
                Capsule()
                    .fill(tint)
                    .frame(width: 3, height: 13)
                    .offset(y: -12)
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
