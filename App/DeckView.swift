import Analysis
import AudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// One deck: track info, waveforms, transport and tempo.
struct DeckView: View {
    let deck: Deck
    /// The opposite deck, which SYNC follows.
    let other: Deck
    let tint: Color

    @State private var isImporting = false
    @State private var isCueHeld = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ScrollingWaveform(deck: deck)
                .frame(height: 96)
            WaveformOverview(deck: deck, tint: tint)
                .frame(height: 40)
            times
            analysisRow
            PerformancePanel(deck: deck, tint: tint)
            HStack(alignment: .bottom, spacing: 16) {
                transport
                Spacer(minLength: 0)
                tempo
            }
        }
        .padding(16)
        .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 14))
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result {
                Task { await deck.load(url: url) }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(deck.name)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(.black)
                .frame(width: 38, height: 38)
                .background(tint, in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(deck.title ?? "Sin pista")
                    .font(.headline)
                    .lineLimit(1)
                if let error = deck.loadError {
                    Text(error).font(.subheadline).foregroundStyle(.red).lineLimit(2)
                } else {
                    Text(deck.artist ?? (deck.hasTrack ? "Artista desconocido" : "Carga un archivo de audio"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if deck.isLoading {
                ProgressView()
            } else {
                Button {
                    isImporting = true
                } label: {
                    Label("Cargar", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .tint(tint)
            }
        }
    }

    private var times: some View {
        HStack {
            Text(Self.clock(deck.position))
            Spacer()
            Text(String(format: "%+.1f %%", deck.tempoPercent))
                .foregroundStyle(deck.tempoSlider == 0 ? Color.secondary : tint)
            Spacer()
            Text("-" + Self.clock(max(deck.duration - deck.position, 0)))
        }
        .font(.system(.callout, design: .monospaced))
    }

    private var analysisRow: some View {
        HStack(spacing: 10) {
            readout("BPM", deck.bpm.map { String(format: "%.1f", $0) } ?? "--")
            readout("KEY", deck.analysis?.key?.camelot ?? "--")
                .accessibilityValue(deck.analysis?.key?.name ?? "desconocida")

            Spacer(minLength: 0)

            Button("SYNC") { deck.sync(to: other) }
                .buttonStyle(.bordered)
                .tint(tint)
                .disabled(!deck.canSync(to: other))
                .accessibilityLabel("Sincronizar deck \(deck.name) con deck \(other.name)")

            Toggle(isOn: Binding(get: { deck.keyLockEnabled }, set: { deck.setKeyLock($0) })) {
                Label("KEY LOCK", systemImage: deck.keyLockEnabled ? "lock.fill" : "lock.open")
            }
            .toggleStyle(.button)
            .tint(tint)
            .accessibilityLabel("Bloqueo de tono, deck \(deck.name)")
        }
        .font(.system(size: 13, weight: .semibold))
    }

    private func readout(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(.title3, design: .monospaced).weight(.semibold))
        }
        .frame(minWidth: 62, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var transport: some View {
        HStack(spacing: 14) {
            // CUE acts on press and on release, so it uses a gesture instead of a Button.
            Text("CUE")
                .font(.system(size: 17, weight: .bold))
                .frame(width: 84, height: 84)
                .background(Color(white: isCueHeld ? 0.34 : 0.17), in: Circle())
                .overlay(Circle().stroke(Color.orange, lineWidth: 3))
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !isCueHeld else { return }
                            isCueHeld = true
                            deck.cuePressed()
                        }
                        .onEnded { _ in
                            isCueHeld = false
                            deck.cueReleased()
                        }
                )
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Cue, deck \(deck.name)")

            Button {
                deck.togglePlay()
            } label: {
                Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30))
                    .frame(width: 84, height: 84)
                    .background(Color(white: 0.17), in: Circle())
                    .overlay(Circle().stroke(Color.green, lineWidth: 3))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(deck.isPlaying ? "Pausa, deck \(deck.name)" : "Reproducir, deck \(deck.name)")
        }
        .opacity(deck.hasTrack ? 1 : 0.4)
        .disabled(!deck.hasTrack)
    }

    private var tempo: some View {
        VStack(spacing: 8) {
            // Pitch-fader convention: pulling down speeds up.
            Fader(
                label: "Tempo, deck \(deck.name)",
                value: Binding(get: { deck.tempoSlider }, set: { deck.setTempoSlider($0) }),
                range: -1...1,
                defaultValue: 0,
                inverted: true
            )
            .frame(width: 48, height: 150)

            Menu {
                ForEach(Deck.TempoRange.allCases, id: \.self) { range in
                    Button(range.label) { deck.setTempoRange(range) }
                }
            } label: {
                Text(deck.tempoRange.label)
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 52)
            }
            .buttonStyle(.bordered)
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let tenths = Int((seconds * 10).rounded(.down))
        return String(format: "%02d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }
}
