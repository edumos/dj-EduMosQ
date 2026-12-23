import SwiftUI

/// Peak meter covering -48…0 dBFS: green, then amber, then red near full scale.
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

    private var color: Color {
        if fraction > 0.96 { return .red }
        if fraction > 0.8 { return .yellow }
        return .green
    }

    var body: some View {
        GeometryReader { proxy in
            let vertical = axis == .vertical
            ZStack(alignment: vertical ? .bottom : .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.14))
                RoundedRectangle(cornerRadius: 2)
                    .fill(color)
                    .frame(
                        width: vertical ? nil : proxy.size.width * fraction,
                        height: vertical ? proxy.size.height * fraction : nil
                    )
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((fraction * 100).rounded())) por ciento")
    }
}
