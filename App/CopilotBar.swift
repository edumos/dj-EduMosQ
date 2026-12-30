import Analysis
import AudioEngine
import SwiftUI

/// What the copilot has to say right now.
struct CopilotMessage: Equatable {
    enum Tone: Equatable {
        /// Nothing to act on.
        case idle
        case info
        /// Act now.
        case go
        case warning
    }

    var text: String
    var tone: Tone

    /// The line for the current state of the decks. `plan` is the transition
    /// automix has planned, if it is running.
    static func current(advice: TransitionAdvice?, plan: MixPlan?, automixRunning: Bool, armed: Bool) -> CopilotMessage {
        if automixRunning {
            guard let plan else {
                return CopilotMessage(text: String(localized: "Automix en marcha. Preparo la siguiente pista."), tone: .info)
            }
            return CopilotMessage(text: String(localized: "Próxima mezcla: \(describe(plan))."), tone: .info)
        }
        guard let advice else {
            return CopilotMessage(
                text: String(localized: "Pon a sonar un deck y carga otra pista: te aviso cuándo mezclar."), tone: .idle
            )
        }

        var parts: [String] = []
        var tone = Tone.info
        let beats = advice.beatsToNextPhrase.map { Int($0.rounded(.up)) }
        switch advice.timing {
        case .now:
            parts.append(String(localized: "¡Entra ahora!"))
            tone = .go
        case .soon, .wait:
            if let beats {
                parts.append(armed ? String(localized: "Entra sola en \(beats) tiempos.") : String(localized: "Frase en \(beats) tiempos."))
            }
            if advice.timing == .soon { tone = .go }
        case .late:
            parts.append(String(localized: "Ya no queda una frase entera: haz una mezcla corta."))
            tone = .warning
        case .unknown:
            parts.append(String(localized: "Esta pista no tiene rejilla de compás: mezcla de oído."))
        }

        if let from = advice.outgoingKey, let to = advice.incomingKey {
            switch advice.harmony {
            case .compatible:
                parts.append(String(localized: "Tonalidades compatibles (\(from.camelot) → \(to.camelot))."))
            case .clash:
                parts.append(String(localized: "Las tonalidades chocan (\(from.camelot) → \(to.camelot))."))
                if tone == .info { tone = .warning }
            case .unknown:
                break
            }
        }
        if let difference = advice.tempoDifferencePercent, !advice.tempoMatched {
            let change = String(format: "%+.1f %%", difference)
            parts.append(String(localized: "Tempo \(change)."))
        }
        return CopilotMessage(text: parts.joined(separator: " "), tone: tone)
    }

    static func describe(_ plan: MixPlan) -> String {
        switch plan.style {
        case .stemSwap: String(localized: "cambio de melodías, \(plan.lengthBeats) tiempos")
        case .bassSwap: String(localized: "cambio de graves, \(plan.lengthBeats) tiempos")
        case .filterFade: String(localized: "fundido con filtro, \(Int(plan.lengthSeconds.rounded())) s")
        case .filterSweep: String(localized: "barrido de filtro, \(plan.lengthBeats) tiempos")
        case .echoOut: String(localized: "eco y corte en la frase")
        case .rollDrop: String(localized: "redoble y entrada en la parte fuerte")
        case .loopBlend: String(localized: "mezcla sobre un loop, \(plan.lengthBeats) tiempos")
        case .vocalOver: String(localized: "voz sobre la base nueva, \(plan.lengthBeats) tiempos")
        }
    }
}

/// The copilot's line across the top of the screen: what is about to happen,
/// and buttons to act on it. Touch the text for the details.
struct CopilotBar: View {
    @Environment(MixerEngine.self) private var mixer
    @Environment(TransitionAssistant.self) private var assistant
    @Environment(AutomixController.self) private var automix
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showsDetail = false
    @State private var libraryDeck: Int?

    var body: some View {
        let message = CopilotMessage.current(
            advice: assistant.advice, plan: automix.plan,
            automixRunning: automix.isRunning, armed: assistant.isArmed
        )
        let color = Self.color(message.tone)

        HStack(spacing: 12) {
            CopilotOrb(color: color)
            if sizeClass == .regular {
                Text("COPILOTO")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(3)
                    .foregroundStyle(color)
                    .fixedSize()
            }
            Button {
                showsDetail = true
            } label: {
                Text(message.text)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Neon.ice)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copiloto. \(message.text)")
            .accessibilityHint("Abre los detalles de la transición")
            .popover(isPresented: $showsDetail) {
                TransitionDetail()
                    .frame(minWidth: 340)
                    .presentationCompactAdaptation(.popover)
            }

            actions
        }
        .font(.system(size: 12, weight: .bold))
        .tint(color)
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(color.opacity(0.07), in: Chamfer(cut: 10))
        .overlay(Chamfer(cut: 10).strokeBorder(color.opacity(0.6), lineWidth: 1))
        .sheet(isPresented: Binding(get: { libraryDeck != nil }, set: { if !$0 { libraryDeck = nil } })) {
            if let libraryDeck, mixer.decks.indices.contains(libraryDeck) {
                LibraryView(target: mixer.decks[libraryDeck])
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if automix.isRunning {
            Button("PASAR YA") { automix.skip() }
                .buttonStyle(.neon)
                .accessibilityLabel("Pasar ya a la siguiente pista")
        } else if assistant.advice != nil {
            Toggle(assistant.isArmed ? String(localized: "ENTRARÁ SOLA") : String(localized: "ENTRAR EN LA FRASE"), isOn: Binding(
                get: { assistant.isArmed },
                set: { assistant.setArmed($0) }
            ))
            .toggleStyle(.neon)
            if sizeClass == .regular {
                Button("OTRA PISTA") { libraryDeck = assistant.incomingIndex }
                    .buttonStyle(.neon)
            }
        } else {
            Button("BIBLIOTECA") {
                libraryDeck = mixer.decks.first(where: { !$0.isPlaying })?.index ?? 0
            }
            .buttonStyle(.neon)
        }
    }

    private static func color(_ tone: CopilotMessage.Tone) -> Color {
        switch tone {
        case .idle: Neon.ice
        case .info: Neon.lime
        case .go: Neon.lime
        case .warning: Neon.amber
        }
    }
}

/// The copilot's mark: a dot inside a ring that keeps turning.
private struct CopilotOrb: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turned = false

    var body: some View {
        ZStack {
            Circle().fill(color).frame(width: 8, height: 8)
            Circle()
                .trim(from: 0, to: 0.7)
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 18, height: 18)
                .rotationEffect(.degrees(turned ? 360 : 0))
            Circle().stroke(color.opacity(0.4), lineWidth: 1).frame(width: 26, height: 26)
        }
        .neonGlow(color, radius: 5)
        .frame(width: 28, height: 28)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) { turned = true }
        }
        .accessibilityHidden(true)
    }
}

/// The energy of the whole set as automix has ordered it: one dot per track,
/// the one playing lit.
struct SetArcView: View {
    /// Energy of each track in playing order, 0…1; negative where unknown.
    let energies: [Double]
    let current: Int

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("ARCO DEL SET").font(.system(size: 9, weight: .bold)).tracking(2).foregroundStyle(Neon.lime)
                Text("pista \(min(current + 1, max(energies.count, 1))) de \(energies.count)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
            Canvas { context, size in
                let known = energies.filter { $0 >= 0 }
                guard energies.count > 1, size.width > 20 else { return }
                let low = known.min() ?? 0
                let high = max(known.max() ?? 1, low + 0.0001)
                let step = (size.width - 12) / CGFloat(energies.count - 1)
                var points: [CGPoint] = []
                for (index, energy) in energies.enumerated() {
                    let level = energy < 0 ? 0.5 : (energy - low) / (high - low)
                    points.append(CGPoint(
                        x: 6 + CGFloat(index) * step,
                        y: size.height - 6 - CGFloat(level) * (size.height - 12)
                    ))
                }
                var line = Path()
                line.addLines(points)
                context.stroke(line, with: .color(Neon.lime.opacity(0.5)), lineWidth: 1.5)
                for (index, point) in points.enumerated() {
                    let radius: CGFloat = index == current ? 4.5 : 3
                    let dot = Path(ellipseIn: CGRect(
                        x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2
                    ))
                    if index < current {
                        context.fill(dot, with: .color(Neon.lime.opacity(0.4)))
                    } else if index == current {
                        context.fill(dot, with: .color(Neon.lime))
                    } else {
                        context.fill(dot, with: .color(Neon.background))
                        context.stroke(dot, with: .color(Neon.lime), lineWidth: 1.5)
                    }
                }
            }
            .frame(minWidth: 60, maxWidth: 320)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .overlay(Rectangle().strokeBorder(Neon.lime.opacity(0.35), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("Arco de energía del set")
        .accessibilityValue("Pista \(current + 1) de \(energies.count)")
    }
}
