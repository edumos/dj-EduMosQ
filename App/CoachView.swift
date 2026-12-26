import Analysis
import SwiftUI

/// Learning mode: guided exercises scored on the real decks. Shown as a low
/// sheet so the decks stay reachable.
struct CoachView: View {
    @Environment(CoachController.self) private var coach

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("APRENDER").font(.headline)
                Spacer(minLength: 0)
                Picker(
                    "Ejercicio",
                    selection: Binding(get: { coach.challenge }, set: { coach.start($0) })
                ) {
                    ForEach(CoachChallenge.allCases) { challenge in
                        Text(Self.pickerTitle(challenge, best: coach.bestScore(for: challenge))).tag(challenge)
                    }
                }
                .pickerStyle(.menu)
            }
            Text(Self.instructions(coach.challenge))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let status = coach.status {
                BeatOffsetMeter(status: status)
                verdict(status)
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Neon.sheet)
        .preferredColorScheme(.dark)
        .onAppear { coach.start(coach.challenge) }
        .onDisappear { coach.stop() }
    }

    @ViewBuilder
    private func verdict(_ status: CoachStatus) -> some View {
        switch status.phase {
        case .waiting(let hint):
            Label(Self.text(hint), systemImage: "hand.point.up.left.fill").foregroundStyle(.secondary)
        case .running:
            ProgressView(value: status.progress)
        case .passed(let score):
            HStack {
                Label("¡Conseguido! \(score) puntos", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text(String(repeating: "★", count: MixCoach.stars(forScore: score)))
                    .foregroundStyle(.yellow)
                Spacer(minLength: 0)
                Button("Repetir") { coach.start(coach.challenge) }.buttonStyle(.neon)
            }
        case .failed(let failure):
            HStack {
                Label(Self.text(failure), systemImage: "xmark.octagon.fill").foregroundStyle(.orange)
                Spacer(minLength: 0)
                Button("Reintentar") { coach.start(coach.challenge) }.buttonStyle(.neon)
            }
        }
    }

    private static func title(_ challenge: CoachChallenge) -> String {
        switch challenge {
        case .matchTempo: String(localized: "1. Igualar el tempo")
        case .holdBeats: String(localized: "2. Mantener el compás")
        case .phraseEntry: String(localized: "3. Entrar en la frase")
        case .fullMix: String(localized: "4. Mezcla completa")
        }
    }

    private static func pickerTitle(_ challenge: CoachChallenge, best: Int?) -> String {
        guard let best else { return title(challenge) }
        return "\(title(challenge)) · \(best)"
    }

    private static func instructions(_ challenge: CoachChallenge) -> String {
        switch challenge {
        case .matchTempo:
            String(localized: "Carga dos pistas de BPM distinto y mueve el fader de tempo de una hasta que las dos vayan igual. Mantenlo dos segundos.")
        case .holdBeats:
            String(localized: "Con las dos pistas sonando, consigue que los golpes coincidan y aguanta 16 beats seguidos. Empuja o frena una pista arrastrando su waveform.")
        case .phraseEntry:
            String(localized: "Pon a sonar un deck y lanza el otro justo cuando empiece una frase (cada 16 beats). Tienes un beat de margen.")
        case .fullMix:
            String(localized: "Empieza con un solo deck sonando. Mete el otro, mantén los dos a compás al menos 16 beats y saca el primero. La nota es el tiempo que fueron a compás.")
        }
    }

    private static func text(_ hint: CoachStatus.Hint) -> String {
        switch hint {
        case .loadBothTracks: String(localized: "Carga una pista con BPM en cada deck.")
        case .playOneDeck: String(localized: "Pon a sonar un deck.")
        case .playBothDecks: String(localized: "Pon a sonar los dos decks.")
        case .onlyOneDeckAudible: String(localized: "Deja que se oiga un solo deck para empezar.")
        }
    }

    private static func text(_ failure: CoachStatus.Failure) -> String {
        switch failure {
        case .offPhrase(let beats):
            String(localized: "Entraste a \(String(format: "%.1f", beats)) beats de la frase.")
        case .tooShort(let beats):
            String(localized: "Mezcla demasiado corta: \(beats) beats juntos.")
        }
    }
}

/// Shows how far apart the two decks' beats are, and their tempo difference.
struct BeatOffsetMeter: View {
    let status: CoachStatus
    /// Offset shown at either end of the scale, in milliseconds.
    private let range = 120.0

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let offset = min(max((status.beatOffsetMilliseconds ?? 0) / range, -1), 1)
                ZStack {
                    Capsule().fill(Color(white: 0.2))
                    // The zone that sounds as one beat.
                    Capsule()
                        .fill(Color.green.opacity(0.35))
                        .frame(width: width * MixCoach.beatTolerance * 1000 / range)
                    if status.beatOffsetMilliseconds != nil {
                        Circle()
                            .fill(status.isOnBeat ? Color.green : Color.orange)
                            .frame(width: 18, height: 18)
                            .offset(x: offset * (width - 18) / 2)
                    }
                }
            }
            .frame(height: 20)
            HStack {
                Text("B adelantado")
                Spacer()
                Text(label).monospacedDigit().foregroundStyle(.primary)
                Spacer()
                Text("B atrasado")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel("Diferencia entre los decks")
        .accessibilityValue(label)
    }

    private var label: String {
        guard let offset = status.beatOffsetMilliseconds, let tempo = status.tempoDifferencePercent else {
            return String(localized: "sin datos")
        }
        return String(format: "%+.0f ms · tempo %+.2f %%", offset, tempo) // the same in every language
    }
}
