import Analysis
import AudioEngine
import SwiftUI

/// Bottom-bar button with the assistant's verdict at a glance. Opens the
/// details.
struct TransitionButton: View {
    @Environment(TransitionAssistant.self) private var assistant
    @State private var showsDetail = false

    var body: some View {
        Button {
            showsDetail = true
        } label: {
            Label(title, systemImage: "arrow.left.arrow.right")
                .monospacedDigit()
        }
        .tint(tint)
        .accessibilityLabel("Asistente de transición. \(title)")
        .popover(isPresented: $showsDetail) {
            TransitionDetail()
                .frame(minWidth: 340)
                .presentationCompactAdaptation(.popover)
        }
    }

    private var title: String {
        guard let advice = assistant.advice else { return "Mezcla" }
        if assistant.isArmed { return "Entra sola en \(Self.beats(advice))" }
        switch advice.timing {
        case .now: return "¡Entra ahora!"
        case .late: return "Sin frases"
        case .unknown: return "Mezcla"
        case .wait, .soon: return "Frase en \(Self.beats(advice))"
        }
    }

    private var tint: Color? {
        guard let advice = assistant.advice else { return nil }
        if assistant.isArmed { return Color.purple }
        switch advice.timing {
        case .now: return Color.green
        case .soon: return Color.yellow
        case .late: return Color.red
        case .wait, .unknown: return nil
        }
    }

    static func beats(_ advice: TransitionAdvice) -> String {
        guard let beats = advice.beatsToNextPhrase else { return "–" }
        return "\(Int(beats.rounded(.up)))"
    }
}

/// Key, tempo and phrase advice for the current pair of decks.
struct TransitionDetail: View {
    @Environment(TransitionAssistant.self) private var assistant
    @Environment(MixerEngine.self) private var mixer

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ASISTENTE DE TRANSICIÓN").font(.headline)
            if let advice = assistant.advice, let from = assistant.outgoingIndex, let to = assistant.incomingIndex {
                Text("Del deck \(mixer.decks[from].name) al deck \(mixer.decks[to].name)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                keyRow(advice)
                tempoRow(advice)
                phraseRow(advice)
                armButton(advice)
            } else {
                Text("Pon a sonar un deck y carga una pista en el otro. Aquí verás si encajan en tonalidad y tempo, y en qué momento conviene que entre la segunda.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker(
                "Largo de la frase",
                selection: Binding(get: { assistant.phraseBeats }, set: { assistant.setPhraseBeats($0) })
            ) {
                Text("Frases de 16 beats").tag(16)
                Text("Frases de 32 beats").tag(32)
            }
            .pickerStyle(.segmented)
        }
        .padding(18)
        .preferredColorScheme(.dark)
    }

    private func row(_ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func keyRow(_ advice: TransitionAdvice) -> some View {
        let names = "\(Self.keyName(advice.outgoingKey)) → \(Self.keyName(advice.incomingKey))"
        switch advice.harmony {
        case .compatible:
            return row("checkmark.circle.fill", .green, names, "Tonalidades compatibles: puedes mezclar melodías.")
        case .clash:
            return row(
                "exclamationmark.triangle.fill", .orange, names,
                "Las tonalidades chocan: mezcla rápido o solo sobre la percusión."
            )
        case .unknown:
            return row("questionmark.circle", .secondary, names, "Falta la tonalidad de alguna pista.")
        }
    }

    @ViewBuilder
    private func tempoRow(_ advice: TransitionAdvice) -> some View {
        if let difference = advice.tempoDifferencePercent {
            if advice.tempoMatched {
                row("checkmark.circle.fill", .green, "Tempo igualado", "Las dos pistas van a la misma velocidad.")
            } else {
                HStack(alignment: .top) {
                    row(
                        "metronome.fill", .orange,
                        String(format: "Tempo: %+.1f %%", difference),
                        "La pista que entra va más \(difference > 0 ? "rápida" : "lenta")."
                    )
                    Spacer(minLength: 8)
                    Button("Igualar") { assistant.matchTempo() }
                        .buttonStyle(.bordered)
                }
            }
        } else {
            row("questionmark.circle", .secondary, "Tempo desconocido", "Falta el BPM de alguna pista.")
        }
    }

    @ViewBuilder
    private func phraseRow(_ advice: TransitionAdvice) -> some View {
        switch advice.timing {
        case .unknown:
            row("questionmark.circle", .secondary, "Sin rejilla de beats", "No se pueden contar las frases de la pista que suena.")
        case .late:
            row(
                "exclamationmark.triangle.fill", .red, "Ya no queda una frase entera",
                "La pista está terminando: entra cuanto antes."
            )
        case .now:
            row("play.circle.fill", .green, "¡Entra ahora!", "Acaba de empezar una frase.")
        case .wait, .soon:
            VStack(alignment: .leading, spacing: 6) {
                row(
                    "music.note", advice.timing == .soon ? .yellow : .secondary,
                    "Próxima frase en \(TransitionButton.beats(advice)) beats",
                    Self.remaining(advice)
                )
                ProgressView(value: Self.phraseProgress(advice))
                    .tint(advice.timing == .soon ? Color.yellow : Color.accentColor)
            }
        }
    }

    @ViewBuilder
    private func armButton(_ advice: TransitionAdvice) -> some View {
        if advice.beatsToNextPhrase != nil {
            Button {
                assistant.setArmed(!assistant.isArmed)
            } label: {
                Text(assistant.isArmed ? "Cancelar la entrada automática" : "Entrar sola en la próxima frase")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(assistant.isArmed ? Color.red : Color.purple)
        }
    }

    private static func keyName(_ key: MusicalKey?) -> String {
        guard let key else { return "?" }
        return "\(key.camelot) (\(key.name))"
    }

    private static func phraseProgress(_ advice: TransitionAdvice) -> Double {
        guard let beats = advice.beatsToNextPhrase, advice.phraseBeats > 0 else { return 0 }
        return min(max(1 - beats / Double(advice.phraseBeats), 0), 1)
    }

    private static func remaining(_ advice: TransitionAdvice) -> String {
        guard let phrases = advice.phrasesLeft else { return "" }
        switch phrases {
        case 0: return "Es la última frase de la pista."
        case 1: return "Después queda 1 frase para mezclar."
        default: return "Después quedan \(phrases) frases para mezclar."
        }
    }
}
