import SwiftUI
import UIKit

/// The colours of one look of the app.
struct Palette {
    var background: Color
    var panelTop: Color
    var panelBottom: Color
    var sheet: Color
    var well: Color
    var groove: Color
    /// Deck A, deck B and the controls that belong to neither.
    var deckA: Color
    var deckB: Color
    var accent: Color
    /// On, warning and danger keep their meaning in every look.
    var on: Color
    var warning: Color
    var danger: Color
    var neutral: Color

    fileprivate static func tone(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(red: red, green: green, blue: blue)
    }
}

/// A look for the whole app: its colours and the shape of its corners.
enum Skin: String, CaseIterable, Identifiable {
    case club, sunset, emerald, gold, graphite

    var id: String { rawValue }

    var name: String {
        switch self {
        case .club: String(localized: "Club neón")
        case .sunset: String(localized: "Atardecer")
        case .emerald: String(localized: "Esmeralda")
        case .gold: String(localized: "Oro negro")
        case .graphite: String(localized: "Grafito")
        }
    }

    /// Round corners instead of cut ones.
    var isRounded: Bool {
        self == .sunset || self == .graphite
    }

    var palette: Palette {
        let tone = Palette.tone
        switch self {
        case .club:
            return Palette(
                background: tone(0.02, 0.027, 0.05), panelTop: tone(0.04, 0.075, 0.115),
                panelBottom: tone(0.028, 0.05, 0.085), sheet: tone(0.03, 0.05, 0.085),
                well: tone(0.012, 0.02, 0.04), groove: tone(0.09, 0.17, 0.24),
                deckA: tone(0.13, 0.89, 1.0), deckB: tone(1.0, 0.24, 0.83), accent: tone(0.62, 0.42, 1.0),
                on: tone(0.61, 1.0, 0.29), warning: tone(1.0, 0.69, 0.13), danger: tone(1.0, 0.3, 0.42),
                neutral: tone(0.86, 0.9, 1.0)
            )
        case .sunset:
            return Palette(
                background: tone(0.05, 0.025, 0.035), panelTop: tone(0.115, 0.06, 0.07),
                panelBottom: tone(0.085, 0.04, 0.055), sheet: tone(0.085, 0.04, 0.05),
                well: tone(0.035, 0.015, 0.02), groove: tone(0.24, 0.13, 0.13),
                deckA: tone(1.0, 0.5, 0.25), deckB: tone(1.0, 0.35, 0.75), accent: tone(0.78, 0.45, 1.0),
                on: tone(0.55, 1.0, 0.5), warning: tone(1.0, 0.84, 0.2), danger: tone(1.0, 0.22, 0.28),
                neutral: tone(1.0, 0.93, 0.88)
            )
        case .emerald:
            return Palette(
                background: tone(0.015, 0.04, 0.035), panelTop: tone(0.035, 0.095, 0.085),
                panelBottom: tone(0.025, 0.065, 0.06), sheet: tone(0.025, 0.065, 0.06),
                well: tone(0.01, 0.028, 0.025), groove: tone(0.08, 0.22, 0.19),
                deckA: tone(0.2, 1.0, 0.7), deckB: tone(1.0, 0.8, 0.3), accent: tone(0.35, 0.8, 1.0),
                on: tone(0.8, 1.0, 0.35), warning: tone(1.0, 0.58, 0.12), danger: tone(1.0, 0.3, 0.42),
                neutral: tone(0.88, 1.0, 0.95)
            )
        case .gold:
            return Palette(
                background: tone(0.03, 0.028, 0.022), panelTop: tone(0.085, 0.078, 0.06),
                panelBottom: tone(0.058, 0.052, 0.04), sheet: tone(0.06, 0.054, 0.042),
                well: tone(0.02, 0.018, 0.014), groove: tone(0.2, 0.18, 0.13),
                deckA: tone(1.0, 0.86, 0.45), deckB: tone(1.0, 0.5, 0.4), accent: tone(0.95, 0.85, 0.6),
                on: tone(0.6, 1.0, 0.4), warning: tone(1.0, 0.55, 0.05), danger: tone(1.0, 0.25, 0.35),
                neutral: tone(1.0, 0.96, 0.88)
            )
        case .graphite:
            return Palette(
                background: tone(0.03, 0.03, 0.035), panelTop: tone(0.09, 0.09, 0.1),
                panelBottom: tone(0.06, 0.06, 0.07), sheet: tone(0.06, 0.06, 0.07),
                well: tone(0.02, 0.02, 0.024), groove: tone(0.2, 0.2, 0.22),
                deckA: tone(0.45, 0.75, 1.0), deckB: tone(1.0, 0.6, 0.3), accent: tone(0.85, 0.87, 0.92),
                on: tone(0.5, 0.95, 0.45), warning: tone(1.0, 0.78, 0.2), danger: tone(1.0, 0.3, 0.38),
                neutral: tone(0.92, 0.93, 0.96)
            )
        }
    }

    static var saved: Skin {
        UserDefaults.standard.string(forKey: "skin").flatMap(Skin.init(rawValue:)) ?? .club
    }
}

/// Keeps the look the user chose and repaints the app when it changes.
@MainActor
@Observable
final class SkinController {
    var current = Skin.saved {
        didSet {
            guard current != oldValue else { return }
            UserDefaults.standard.set(current.rawValue, forKey: "skin")
            Neon.skin = current
            Self.dressSystemControls()
        }
    }

    /// The parts UIKit draws: segmented pickers and navigation bars.
    static func dressSystemControls() {
        let segmented = UISegmentedControl.appearance()
        segmented.selectedSegmentTintColor = UIColor(Neon.violet)
        segmented.setTitleTextAttributes([.foregroundColor: UIColor.black], for: .selected)
        segmented.setTitleTextAttributes([.foregroundColor: UIColor(white: 0.78, alpha: 1)], for: .normal)

        // Navigation bars: dark glass with instrument lettering.
        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        bar.backgroundColor = UIColor(Neon.background).withAlphaComponent(0.88)
        bar.shadowColor = UIColor(Neon.cyan).withAlphaComponent(0.35)
        let lettering: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 15, weight: .bold),
            .kern: 2.5,
            .foregroundColor: UIColor(Neon.ice),
        ]
        bar.titleTextAttributes = lettering
        bar.largeTitleTextAttributes = lettering.merging([
            .font: UIFont.monospacedSystemFont(ofSize: 28, weight: .heavy),
        ]) { _, new in new }
        let navigation = UINavigationBar.appearance()
        navigation.standardAppearance = bar
        navigation.compactAppearance = bar
        navigation.scrollEdgeAppearance = bar
    }
}

/// Draws its content again from nothing when the look changes, so every
/// colour is read anew.
struct Skinned<Content: View>: View {
    @Environment(SkinController.self) private var skins
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .tint(Neon.violet)
            .id(skins.current)
    }
}

/// The looks to choose from, each shown with its own colours.
struct SkinPicker: View {
    @Environment(SkinController.self) private var skins

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Skin.allCases) { skin in
                    Button {
                        skins.current = skin
                    } label: {
                        swatch(skin)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(skin.name)
                    .accessibilityAddTraits(skins.current == skin ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func swatch(_ skin: Skin) -> some View {
        let palette = skin.palette
        let isCurrent = skins.current == skin
        let shape = RoundedRectangle(cornerRadius: skin.isRounded ? 10 : 3, style: .continuous)
        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(Array([palette.deckA, palette.accent, palette.deckB].enumerated()), id: \.offset) { _, colour in
                    Capsule().fill(colour).frame(width: 8, height: 30)
                }
            }
            .frame(width: 92, height: 50)
            .background(
                LinearGradient(colors: [palette.panelTop, palette.background], startPoint: .top, endPoint: .bottom),
                in: shape
            )
            .overlay(shape.strokeBorder(isCurrent ? palette.on : palette.groove, lineWidth: isCurrent ? 2 : 1))
            Text(skin.name)
                .font(.system(size: 11, weight: isCurrent ? .bold : .regular))
                .foregroundStyle(isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        }
    }
}
