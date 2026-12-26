import AudioEngine
import MusicLibrary
import SwiftUI

/// What the safety net has to say, on top of the decks: the music about to
/// run out, the battery, the heat, the sound taken by a call.
struct SafetyBanner: View {
    @Environment(SafetyController.self) private var safety

    var body: some View {
        VStack(spacing: 6) {
            if safety.showsSilenceWarning { silenceWarning }
            ForEach(safety.alerts) { alert in
                row(alert)
            }
            if let note = safety.rescueNote {
                Label(note, systemImage: "lifepreserver.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Neon.lime)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .padding(.top, 6)
        .padding(.horizontal, 12)
        .animation(.easeOut(duration: 0.2), value: safety.alerts)
        .animation(.easeOut(duration: 0.2), value: safety.showsSilenceWarning)
    }

    private var silenceWarning: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(silenceText).monospacedDigit().lineLimit(2)
            Button("Salvar ahora") { safety.rescueNow() }
                .buttonStyle(.borderedProminent)
                .tint(Neon.red)
            Button("Dejar que termine") { safety.letEnd() }
                .buttonStyle(.neon)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Neon.ice)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Neon.red.opacity(0.28), in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Neon.red, lineWidth: 1))
    }

    private var silenceText: String {
        switch safety.silence {
        case .endingSoon(_, let seconds):
            let time = "\(Int(seconds)) s"
            return safety.rescuesAutomatically
                ? String(localized: "La música se acaba en \(time) y no hay otra pista sonando. Rescate automático a los 10 s.")
                : String(localized: "La música se acaba en \(time) y no hay otra pista sonando.")
        case .rescue:
            return String(localized: "La música se acaba ya.")
        case .silent:
            return String(localized: "Silencio: la pista terminó y no suena nada.")
        case .fine:
            return ""
        }
    }

    private func row(_ alert: SafetyController.Alert) -> some View {
        let color = alert.level == .critical ? Neon.red : Neon.amber
        return HStack(spacing: 10) {
            Image(systemName: alert.icon).foregroundStyle(color)
            Text(alert.text).lineLimit(2)
            if alert.offersWake {
                Button("Recuperar el sonido") { safety.wakeSound() }
                    .buttonStyle(.borderedProminent)
                    .tint(Neon.red)
            }
            Button {
                safety.dismiss(alert)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cerrar el aviso")
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Neon.ice)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.8), lineWidth: 1))
    }
}

/// The safety net's switches and what it sees, for the settings sheet.
struct SafetySettingsRows: View {
    @Environment(SafetyController.self) private var safety
    @Environment(MixerEngine.self) private var mixer

    var body: some View {
        @Bindable var safety = safety
        Toggle("Avisar si la música se va a acabar", isOn: $safety.watchesSilence)
        Toggle("Rescate automático", isOn: $safety.rescuesAutomatically)
            .disabled(!safety.watchesSilence)
        LabeledContent("Batería", value: batteryText)
        LabeledContent("Temperatura del iPad", value: heatText)
        LabeledContent("Veces que el sonido se recuperó solo", value: "\(mixer.recoveries)")
    }

    private var batteryText: String {
        guard let level = safety.batteryLevel else { return "—" }
        let percent = "\(Int((level * 100).rounded())) %"
        return safety.isCharging ? String(localized: "\(percent), cargando") : String(localized: "\(percent), sin cargar")
    }

    private var heatText: String {
        switch safety.thermalState {
        case .nominal: return String(localized: "Normal")
        case .fair: return String(localized: "Templado")
        case .serious: return String(localized: "Caliente")
        case .critical: return String(localized: "Muy caliente")
        @unknown default: return "—"
        }
    }
}
