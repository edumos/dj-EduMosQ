import AudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// One deck: track info, playhead, transport and tempo.
struct DeckView: View {
    let deck: Deck
    let tint: Color

    @State private var isImporting = false
    @State private var isCueHeld = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ScrubBar(deck: deck, tint: tint)
                .frame(height: 44)
            times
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

/// Playhead bar. Touch or drag anywhere to seek. Replaced by the waveform in Phase 2.
private struct ScrubBar: View {
    let deck: Deck
    let tint: Color

    private var progress: CGFloat {
        deck.duration > 0 ? CGFloat(min(deck.position / deck.duration, 1)) : 0
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.16))
                RoundedRectangle(cornerRadius: 6)
                    .fill(tint.opacity(0.45))
                    .frame(width: proxy.size.width * progress)
                if deck.hasTrack {
                    Rectangle()
                        .fill(Color.orange)
                        .frame(width: 2)
                        .offset(x: proxy.size.width * CGFloat(deck.cuePoint / deck.duration) - 1)
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2)
                        .offset(x: proxy.size.width * progress - 1)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { gesture in
                    guard deck.hasTrack, proxy.size.width > 0 else { return }
                    let fraction = min(max(gesture.location.x / proxy.size.width, 0), 1)
                    deck.seek(to: Double(fraction) * deck.duration)
                }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Posición, deck \(deck.name)")
        .accessibilityValue("\(Int((progress * 100).rounded())) por ciento")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: deck.seek(to: deck.position + 5)
            case .decrement: deck.seek(to: deck.position - 5)
            @unknown default: break
            }
        }
    }
}
