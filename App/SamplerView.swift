import AudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// Sampler pads. Shown as a low sheet so the decks stay reachable.
struct SamplerView: View {
    @Environment(MixerEngine.self) private var mixer
    @State private var importingPad: Int?

    private var sampler: Sampler { mixer.sampler }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Text("SAMPLER").font(.headline)
                if let error = sampler.loadError {
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(2)
                }
                Spacer(minLength: 0)
                Fader(
                    label: String(localized: "Volumen del sampler"),
                    value: Binding(get: { sampler.volume }, set: { sampler.setVolume($0) }),
                    range: 0...1,
                    defaultValue: 0.8,
                    axis: .horizontal
                )
                .frame(width: 180, height: 36)
                Button("Parar") { sampler.stopAll() }
                    .buttonStyle(.neon)
            }

            let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(sampler.pads) { pad in
                    padView(pad)
                }
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Neon.sheet)
        .preferredColorScheme(.dark)
        .fileImporter(
            isPresented: Binding(get: { importingPad != nil }, set: { if !$0 { importingPad = nil } }),
            allowedContentTypes: [.audio]
        ) { result in
            guard let pad = importingPad else { return }
            importingPad = nil
            if case .success(let url) = result {
                Task { await sampler.load(url: url, into: pad) }
            }
        }
    }

    private func padView(_ pad: Sampler.Pad) -> some View {
        let color = WaveformRenderer.hotCueColor(pad.id)
        return PadButton(
            accessibilityLabel: String(localized: "Sampler \(pad.id + 1), \(pad.name ?? "vacío")"),
            color: color,
            isLit: pad.isPlaying,
            onPress: { sampler.trigger(pad.id) }
        ) {
            if pad.isLoading {
                ProgressView()
            } else {
                Text(pad.name ?? String(localized: "Vacío"))
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 22)
            }
        }
        .frame(height: 84)
        .overlay(alignment: .topTrailing) {
            Menu {
                Button("Cargar archivo…") { importingPad = pad.id }
                if !pad.isBuiltIn {
                    Button("Restaurar sonido original") { sampler.restoreBuiltIn(pad.id) }
                }
                Button("Parar") { sampler.stop(pad.id) }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(pad.isPlaying ? Color.black : Color.secondary)
            .accessibilityLabel("Opciones del sampler \(pad.id + 1)")
        }
    }
}
