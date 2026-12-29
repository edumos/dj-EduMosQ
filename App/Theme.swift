import SwiftUI

/// The app's look: a head-up display in a dark club. Thin lines of light,
/// cut corners and instrument readouts. Every colour and shared surface comes
/// from here, so the whole app changes in one place.
enum Neon {
    /// The look in use. Changed only by `SkinController`, on the main thread.
    nonisolated(unsafe) static var skin = Skin.saved {
        didSet { palette = skin.palette }
    }
    nonisolated(unsafe) private static var palette = Skin.saved.palette

    static var background: Color { palette.background }
    static var panelTop: Color { palette.panelTop }
    static var panelBottom: Color { palette.panelBottom }
    /// Backdrop of sheets.
    static var sheet: Color { palette.sheet }
    /// Recessed areas: waveforms, fader grooves, unlit meters.
    static var well: Color { palette.well }
    static var groove: Color { palette.groove }

    /// The names are those of the first look; each look gives them its own colours.
    static var cyan: Color { palette.deckA }
    static var magenta: Color { palette.deckB }
    static var violet: Color { palette.accent }
    static var lime: Color { palette.on }
    static var amber: Color { palette.warning }
    static var red: Color { palette.danger }
    /// Neutral light, for controls that belong to neither deck.
    static var ice: Color { palette.neutral }
}

/// A rectangle with two opposite corners cut off, the shape of every panel
/// and button. Looks with round corners get those instead.
struct Chamfer: InsettableShape {
    var cut: CGFloat = 14
    /// Cut the top-right and bottom-left corners instead of the other two.
    var mirrored = false
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let size = max(min(cut, min(box.width, box.height) / 2), 0)
        if Neon.skin.isRounded {
            return Path(roundedRect: box, cornerRadius: size * 0.8, style: .continuous)
        }
        var path = Path()
        if mirrored {
            path.move(to: CGPoint(x: box.minX, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX - size, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.minY + size))
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX + size, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX, y: box.maxY - size))
        } else {
            path.move(to: CGPoint(x: box.minX + size, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - size))
            path.addLine(to: CGPoint(x: box.maxX - size, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX, y: box.minY + size))
        }
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> Chamfer {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

/// The room behind everything: near black, a faint measuring grid, and a wash
/// of each deck's light coming from its side.
struct ClubBackdrop: View {
    var body: some View {
        ZStack {
            Neon.background
            Canvas { context, size in
                var grid = Path()
                var x: CGFloat = 0
                while x < size.width {
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: size.height))
                    x += 32
                }
                var y: CGFloat = 0
                while y < size.height {
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    y += 32
                }
                context.stroke(grid, with: .color(Neon.cyan.opacity(0.05)), lineWidth: 1)
            }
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
    /// A panel with cut corners, edged with light of the given colour.
    func neonPanel(_ tint: Color = Neon.violet, cut: CGFloat = 16, mirrored: Bool = false) -> some View {
        background {
            let shape = Chamfer(cut: cut, mirrored: mirrored)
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
                .shadow(color: tint.opacity(0.22), radius: 12)
        }
    }

    /// Light spilling from a lit element.
    func neonGlow(_ color: Color, radius: CGFloat = 6) -> some View {
        shadow(color: color.opacity(0.8), radius: radius)
    }

    /// Small capitals with wide spacing, for the name of a readout.
    func hudLabel() -> some View {
        font(.system(size: 10, weight: .semibold))
            .tracking(2)
            .foregroundStyle(.secondary)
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
        let shape = Chamfer(cut: 6)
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

// MARK: - Lists and forms

/// A settings screen in the app's look: the club backdrop behind, dark
/// panels for the rows and light-blue lines between them.
struct HUDForm<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form {
            Group(content: content).hudRows()
        }
        .hudList()
    }
}

/// The same for plain lists, such as the library.
struct HUDList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        List {
            Group(content: content).hudRows()
        }
        .hudList()
    }
}

/// The title above a group of rows: a tick of light and wide capitals.
struct HUDHeader: View {
    var title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(Neon.cyan)
                .frame(width: 3, height: 11)
                .neonGlow(Neon.cyan, radius: 4)
            Text(title)
                .textCase(.uppercase)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(2.5)
                .foregroundStyle(Neon.cyan.opacity(0.9))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct HUDRowBackground: View {
    var body: some View {
        LinearGradient(colors: [Neon.panelTop, Neon.panelBottom], startPoint: .top, endPoint: .bottom)
            .opacity(0.92)
            .overlay(alignment: .leading) {
                Rectangle().fill(Neon.cyan.opacity(0.35)).frame(width: 1)
            }
    }
}

extension View {
    /// Dresses the rows of a list or form.
    func hudRows() -> some View {
        listRowBackground(HUDRowBackground())
            .listRowSeparatorTint(Neon.cyan.opacity(0.16))
    }

    /// Dresses the list or form itself.
    func hudList() -> some View {
        scrollContentBackground(.hidden)
            .background { ClubBackdrop().ignoresSafeArea() }
            .tint(Neon.cyan)
    }
}
