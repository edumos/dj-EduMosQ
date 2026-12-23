import SwiftUI

/// Linear fader, vertical or horizontal. Dragging moves the cap relative to
/// where the touch started, so touching it never makes the value jump.
/// Double-tap to reset.
struct Fader: View {
    let label: String
    @Binding var value: Float
    var range: ClosedRange<Float> = 0...1
    var defaultValue: Float = 1
    var axis: Axis = .vertical
    /// When true on a vertical fader, the top is the minimum (pitch-fader style).
    var inverted = false

    @State private var dragStart: Float?

    private let capLength: CGFloat = 30
    private let capBreadth: CGFloat = 40

    private var span: Float { range.upperBound - range.lowerBound }
    private var normalized: CGFloat { CGFloat((value - range.lowerBound) / span) }

    var body: some View {
        GeometryReader { proxy in
            let vertical = axis == .vertical
            let length = vertical ? proxy.size.height : proxy.size.width
            let travel = max(length - capLength, 1)
            // Fraction of the travel from the top (vertical) or the left (horizontal).
            let offset = vertical ? (inverted ? normalized : 1 - normalized) : normalized

            ZStack {
                Capsule()
                    .fill(Color(white: 0.24))
                    .frame(width: vertical ? 4 : nil, height: vertical ? nil : 4)
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(white: 0.82))
                    .overlay(
                        Rectangle()
                            .fill(Color(white: 0.2))
                            .frame(width: vertical ? nil : 2, height: vertical ? 2 : nil)
                    )
                    .frame(width: vertical ? capBreadth : capLength, height: vertical ? capLength : capBreadth)
                    .position(
                        x: vertical ? proxy.size.width / 2 : capLength / 2 + offset * travel,
                        y: vertical ? capLength / 2 + offset * travel : proxy.size.height / 2
                    )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let start = dragStart ?? value
                        dragStart = start
                        var distance = vertical ? -gesture.translation.height : gesture.translation.width
                        if vertical && inverted { distance = -distance }
                        let moved = start + Float(distance / travel) * span
                        value = min(max(moved, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = defaultValue })
        }
        .frame(minWidth: capBreadth, minHeight: capBreadth)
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
