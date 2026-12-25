import AudioEngine
import SwiftUI

/// Ten-band graphic equaliser on the master. Shown as a low sheet so the
/// decks stay reachable.
struct GraphicEQView: View {
    @Environment(MixerEngine.self) private var mixer
    @State private var tuner = RoomTuner()

    private struct Preset: Identifiable {
        let name: String
        let decibels: [Float]
        var id: String { name }
    }

    /// Gains from 31 Hz to 16 kHz.
    private static let presets: [Preset] = [
        Preset(name: String(localized: "Plano"), decibels: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(name: String(localized: "Más graves"), decibels: [5, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        Preset(name: String(localized: "Más agudos"), decibels: [0, 0, 0, 0, 0, 0, 2, 3, 4, 5]),
        Preset(name: String(localized: "Club"), decibels: [4, 4, 2, 0, -2, -2, 0, 2, 3, 3]),
        Preset(name: String(localized: "Voces"), decibels: [-3, -2, -1, 0, 2, 4, 4, 2, 0, -1]),
        Preset(name: String(localized: "Altavoz pequeño"), decibels: [-9, -3, 3, 3, 0, 0, 1, 2, 2, 1]),
        Preset(name: String(localized: "Noche (menos graves)"), decibels: [-9, -7, -5, -2, 0, 0, 0, 0, 0, 0]),
    ]

    var body: some View {
        VStack(spacing: 10) {
            header
            roomStatus
            // Ten faders do not fit across a phone: there they scroll sideways.
            ViewThatFits(in: .horizontal) {
                bands
                ScrollView(.horizontal) { bands.frame(width: 520) }
            }
            .opacity(mixer.graphicEQEnabled ? 1 : 0.4)
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Neon.sheet)
        .preferredColorScheme(.dark)
    }

    /// What the room measurement is doing or found.
    @ViewBuilder
    private var roomStatus: some View {
        switch tuner.state {
        case .idle:
            EmptyView()
        case .measuring:
            HStack(spacing: 8) {
                ProgressView()
                Text("Midiendo la sala: sonará ruido unos segundos. Guarda silencio.")
            }
            .font(.caption)
        case .done:
            Text("Curva de la sala aplicada. Retócala a tu gusto; el micrófono del dispositivo no es de medición.")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.orange)
        }
    }

    private var bands: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(0..<MixerEngine.graphicEQBandCount, id: \.self) { band in
                bandColumn(band)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("ECUALIZADOR").font(.headline)
            Text("Máster").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Medir sala", systemImage: "mic.fill") {
                Task { await tuner.measure(with: mixer) }
            }
            .buttonStyle(.neon)
            .disabled(tuner.state == .measuring)
            Menu {
                ForEach(Self.presets) { preset in
                    Button(preset.name) { mixer.setGraphicEQ(preset.decibels) }
                }
            } label: {
                Text("Ajustes").neonChip()
            }
            .buttonStyle(.plain)
            Toggle(
                "Activo",
                isOn: Binding(get: { mixer.graphicEQEnabled }, set: { mixer.setGraphicEQEnabled($0) })
            )
            .labelsHidden()
            .accessibilityLabel("Ecualizador activo")
        }
    }

    private func bandColumn(_ band: Int) -> some View {
        let value = mixer.graphicEQ[band]
        return VStack(spacing: 4) {
            Text(Self.gainLabel(value))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(value == 0 ? Color.secondary : Neon.amber)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Fader(
                label: String(localized: "Banda de \(Self.spokenFrequency(band))"),
                value: Binding(
                    get: { mixer.graphicEQ[band] },
                    set: { mixer.setGraphicEQBand(band, decibels: Self.snapped($0)) }
                ),
                range: MixerEngine.graphicEQRange,
                defaultValue: 0
            )
            .frame(height: 200)
            Text(Self.frequencyLabel(band))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    /// Half-decibel steps, with a small dead zone that makes flat easy to hit.
    private static func snapped(_ decibels: Float) -> Float {
        let stepped = (decibels * 2).rounded() / 2
        return abs(stepped) < 0.5 ? 0 : stepped
    }

    private static func gainLabel(_ decibels: Float) -> String {
        if decibels == 0 { return "0" }
        return String(format: "%+.1f", Double(decibels))
    }

    private static func frequencyLabel(_ band: Int) -> String {
        let frequency = MixerEngine.graphicEQFrequencies[band]
        if frequency >= 1000 { return "\(Int((frequency / 1000).rounded()))k" }
        return "\(Int(frequency.rounded()))"
    }

    private static func spokenFrequency(_ band: Int) -> String {
        let frequency = MixerEngine.graphicEQFrequencies[band]
        if frequency >= 1000 { return String(localized: "\(Int((frequency / 1000).rounded())) kilohercios") }
        return String(localized: "\(Int(frequency.rounded())) hercios")
    }
}
