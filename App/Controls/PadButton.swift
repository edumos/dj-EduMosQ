import SwiftUI

/// Performance pad. Acts the moment it is touched, not on lift like a Button,
/// and reports the release for pads that work while held.
struct PadButton<Label: View>: View {
    private let accessibilityLabel: String
    private let color: Color
    private let isLit: Bool
    private let onRelease: () -> Void
    private let onPress: () -> Void
    private let label: Label

    init(
        accessibilityLabel: String, color: Color = .white, isLit: Bool = false,
        onRelease: @escaping () -> Void = {}, onPress: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.accessibilityLabel = accessibilityLabel
        self.color = color
        self.isLit = isLit
        self.onRelease = onRelease
        self.onPress = onPress
        self.label = label()
    }

    @State private var isHeld = false

    var body: some View {
        label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(isLit ? Color.black : color)
            .background(
                isLit ? color.opacity(isHeld ? 1 : 0.88) : color.opacity(isHeld ? 0.3 : 0.08),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.75), lineWidth: 1.5))
            .shadow(color: color.opacity(isLit ? 0.65 : (isHeld ? 0.4 : 0)), radius: 8)
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isHeld else { return }
                        isHeld = true
                        onPress()
                    }
                    .onEnded { _ in
                        isHeld = false
                        onRelease()
                    }
            )
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAction {
                onPress()
                onRelease()
            }
    }
}
