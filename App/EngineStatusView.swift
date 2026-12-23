import AudioEngine
import SwiftUI

/// Diagnostic sheet: engine state, latency figures and a test tone to check
/// the output chain on a real device.
struct EngineStatusView: View {
    @Environment(MixerEngine.self) private var mixer

    var body: some View {
        NavigationStack {
            Form {
                Section("Motor de audio") {
                    LabeledContent("Estado", value: mixer.isRunning ? "En marcha" : "Detenido")
                    LabeledContent("Frecuencia de muestreo", value: "\(Int(mixer.sampleRate)) Hz")
                    LabeledContent("Búfer", value: milliseconds(mixer.bufferDuration))
                    LabeledContent("Latencia de salida", value: milliseconds(mixer.outputLatency))
                    if let error = mixer.lastError {
                        Text(error).foregroundStyle(.red)
                    }
                    Button(mixer.isRunning ? "Detener" : "Iniciar") {
                        if mixer.isRunning { mixer.stop() } else { mixer.start() }
                    }
                }

                Section("Tono de prueba") {
                    Toggle("Activar", isOn: Binding(
                        get: { mixer.testToneEnabled },
                        set: { mixer.setTestTone(enabled: $0) }
                    ))
                    LabeledContent("Frecuencia", value: "\(Int(mixer.testToneFrequency)) Hz")
                    Slider(
                        value: Binding(
                            get: { mixer.testToneFrequency },
                            set: { mixer.setTestTone(enabled: mixer.testToneEnabled, frequency: $0) }
                        ),
                        in: 100...2_000
                    )
                }

                Section("Máster") {
                    LabeledContent("Volumen", value: "\(Int(mixer.masterGain * 100)) %")
                    Slider(
                        value: Binding(get: { mixer.masterGain }, set: { mixer.setMasterGain($0) }),
                        in: 0...1
                    )
                    LevelMeter(label: "Máster izquierdo", peak: mixer.peakLeft, axis: .horizontal)
                        .frame(height: 8)
                    LevelMeter(label: "Máster derecho", peak: mixer.peakRight, axis: .horizontal)
                        .frame(height: 8)
                }
            }
            .navigationTitle("Cabina")
        }
    }

    private func milliseconds(_ seconds: TimeInterval) -> String {
        String(format: "%.1f ms", seconds * 1_000)
    }
}
