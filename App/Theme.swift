import SwiftUI

/// The app's look: a dark club with neon light. Every colour and shared
/// surface comes from here, so the whole app changes in one place.
enum Neon {
    static let background = Color(red: 0.027, green: 0.022, blue: 0.055)
    static let panelTop = Color(red: 0.09, green: 0.08, blue: 0.15)
    static let panelBottom = Color(red: 0.045, green: 0.04, blue: 0.085)
    /// Backdrop of sheets.
    static let sheet = Color(red: 0.055, green: 0.048, blue: 0.1)
    /// Recessed areas: waveforms, fader grooves, unlit meters.
    static let well = Color(red: 0.02, green: 0.017, blue: 0.045)
    static let groove = Color(red: 0.17, green: 0.16, blue: 0.26)

    static let cyan = Color(red: 0.0, green: 0.9, blue: 1.0)
    static let magenta = Color(red: 1.0, green: 0.17, blue: 0.84)
    static let violet = Color(red: 0.62, green: 0.42, blue: 1.0)
    static let lime = Color(red: 0.56, green: 1.0, blue: 0.3)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.1)
    static let red = Color(red: 1.0, green: 0.22, blue: 0.36)
    /// Neutral light, for controls that belong to neither deck.
    static let ice = Color(red: 0.86, green: 0.9, blue: 1.0)
}

/// The room behind everything: near black, with a wash of each deck's light
/// coming from its side.
struct ClubBackdrop: View {
    var body: some View {
        ZStack {
            Neon.background
            RadialGradient(
                colors: [Neon.cyan.opacity(0.17), .clear],
                center: .topLeading, startRadius: 0, endRadius: 560
            )
            RadialGradient(
                colors: [Neon.magenta.opacity(0.17), .clear],
                center: .topTrailing, startRadius: 0, endRadius: 560
            )
            RadialGradient(
                colors: [Neon.violet.opacity(0.14), .clear],
                center: .bottom, startRadius: 0, endRadius: 420
            )
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// A raised panel edged with neon of the given colour.
    func neonPanel(_ tint: Color = Neon.violet, cornerRadius: CGFloat = 16) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            shape
                .fill(LinearGradient(
                    colors: [Neon.panelTop, Neon.panelBottom], startPoint: .top, endPoint: .bottom
                ))
                .overlay(shape.strokeBorder(
                    LinearGradient(
                        colors: [tint.opacity(0.85), tint.opacity(0.12)], startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 1
                ))
                .shadow(color: tint.opacity(0.3), radius: 14)
        }
    }

    /// Light spilling from a lit element.
    func neonGlow(_ color: Color, radius: CGFloat = 6) -> some View {
        shadow(color: color.opacity(0.8), radius: radius)
    }

    /// The look of a neon button, for labels that are not inside a `Button`
    /// (menus keep their own style, so their labels are dressed directly).
    func neonChip(isOn: Bool = false) -> some View {
        modifier(NeonChip(isOn: isOn))
    }
}

/// Outlined in the current tint; filled and glowing when on.
struct NeonChip: ViewModifier {
    var isOn = false
    var isPressed = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let tint = TintShapeStyle()
        content
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .foregroundStyle(isOn ? AnyShapeStyle(Color.black) : AnyShapeStyle(tint))
            .background(
                isOn ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(isPressed ? 0.34 : 0.11)),
                in: shape
            )
            .overlay(shape.strokeBorder(tint.opacity(isOn ? 0 : 0.6), lineWidth: 1))
            .background(shape.fill(tint).blur(radius: 9).opacity(isOn ? 0.7 : (isPressed ? 0.45 : 0)))
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(shape)
    }
}

struct NeonButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(NeonChip(isPressed: configuration.isPressed))
    }
}

extension ButtonStyle where Self == NeonButtonStyle {
    static var neon: NeonButtonStyle { NeonButtonStyle() }
}

/// A toggle drawn as a neon button that stays lit while on.
struct NeonToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label.modifier(NeonChip(isOn: configuration.isOn))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

extension ToggleStyle where Self == NeonToggleStyle {
    static var neon: NeonToggleStyle { NeonToggleStyle() }
}
