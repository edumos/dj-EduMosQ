import SwiftUI

/// Peak meter covering -48…0 dBFS, as a column of lights: green, then amber,
/// then red near full scale.
struct LevelMeter: View {
    let label: String
    /// Linear peak, 0…1 and above.
    let peak: Float
    var axis: Axis = .vertical

    private var fraction: CGFloat {
        guard peak > 0 else { return 0 }
        let decibels = 20 * log10(Double(peak))
        return CGFloat(min(max((decibels + 48) / 48, 0), 1))
    }

    var body: some View {
        let vertical = axis == .vertical
        let level = fraction
        return Canvas { context, size in
            let length = vertical ? size.height : size.width
            let count = max(Int(length / 5), 1)
            let step = length / CGFloat(count)
            let lit = Int((level * CGFloat(count)).rounded())
            for index in 0..<count {
                let place = CGFloat(index) / CGFloat(max(count - 1, 1))
                let color = place > 0.93 ? Neon.red : (place > 0.78 ? Neon.amber : Neon.lime)
                let rect = vertical
                    ? CGRect(
                        x: 0, y: size.height - CGFloat(index + 1) * step + 0.75,
                        width: size.width, height: max(step - 1.5, 1)
                    )
                    : CGRect(
                        x: CGFloat(index) * step + 0.75, y: 0,
                        width: max(step - 1.5, 1), height: size.height
                    )
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1),
                    with: .color(index < lit ? color : color.opacity(0.13))
                )
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((fraction * 100).rounded())) por ciento")
    }
}
