import Analysis
import AudioEngine
import SwiftUI

/// One deck: track info, waveforms, transport and tempo.
struct DeckView: View {
    let deck: Deck
    /// The opposite deck, which SYNC follows.
    let other: Deck
    let tint: Color

    @State private var showsLibrary = false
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
        .neonPanel(tint)
        .sheet(isPresented: $showsLibrary) {
            LibraryView(target: deck)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(deck.name)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(tint)
                .neonGlow(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint, lineWidth: 1.5))
                .neonGlow(tint, radius: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(deck.title ?? "Sin pista")
                    .font(.system(.headline, design: .rounded))
                    .lineLimit(1)
                if let error = deck.loadError {
                    Text(error).font(.subheadline).foregroundStyle(.red).lineLimit(2)
                } else {
                    Text(deck.artist ?? (deck.hasTrack ? "Artista desconocido" : "Elige una pista de la biblioteca"))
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
                    showsLibrary = true
                } label: {
                    Label("Cargar", systemImage: "music.note.list")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.neon)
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
                .buttonStyle(.neon)
                .tint(tint)
                .disabled(!deck.canSync(to: other))
                .accessibilityLabel("Sincronizar deck \(deck.name) con deck \(other.name)")

            Toggle(isOn: Binding(get: { deck.keyLockEnabled }, set: { deck.setKeyLock($0) })) {
                Label("KEY LOCK", systemImage: deck.keyLockEnabled ? "lock.fill" : "lock.open")
            }
            .toggleStyle(.neon)
            .tint(tint)
            .accessibilityLabel("Bloqueo de tono, deck \(deck.name)")
        }
        .font(.system(size: 13, weight: .semibold))
    }

    private func readout(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .foregroundStyle(tint)
                .neonGlow(tint, radius: 5)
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
                .foregroundStyle(Neon.amber)
                .background(Neon.amber.opacity(isCueHeld ? 0.35 : 0.08), in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Neon.amber, lineWidth: 3)
                        .neonGlow(Neon.amber, radius: isCueHeld ? 14 : 5)
                )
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
                    .foregroundStyle(Neon.lime)
                    .background(Neon.lime.opacity(deck.isPlaying ? 0.16 : 0.07), in: Circle())
                    .overlay(BeatRing(deck: deck))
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
                inverted: true,
                tint: tint
            )
            .frame(width: 48, height: 150)

            Menu {
                ForEach(Deck.TempoRange.allCases, id: \.self) { range in
                    Button(range.label) { deck.setTempoRange(range) }
                }
            } label: {
                Text(deck.tempoRange.label)
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 40)
                    .neonChip()
            }
            .buttonStyle(.plain)
            .tint(tint)
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let tenths = Int((seconds * 10).rounded(.down))
        return String(format: "%02d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }
}

/// The ring around the play button. While the deck plays it flashes on every
/// beat and fades until the next one.
private struct BeatRing: View {
    let deck: Deck

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !deck.isPlaying)) { _ in
            // Read here, on the main actor.
            let interval = deck.analysis?.beatInterval ?? 0
            let firstBeat = deck.analysis?.firstBeatOffset ?? 0
            let position = deck.livePosition()
            let pulse = Self.pulse(
                isPlaying: deck.isPlaying, position: position, interval: interval, firstBeat: firstBeat
            )
            Circle()
                .strokeBorder(Neon.lime, lineWidth: 3)
                .shadow(color: Neon.lime.opacity(0.35 + 0.65 * pulse), radius: 4 + 12 * pulse)
        }
    }

    /// 1 on the beat, falling to 0 before the next. A steady glow with no beat grid.
    private static func pulse(isPlaying: Bool, position: Double, interval: Double, firstBeat: Double) -> Double {
        guard isPlaying else { return 0 }
        guard interval > 0.05 else { return 0.4 }
        var phase = ((position - firstBeat) / interval).truncatingRemainder(dividingBy: 1)
        if phase < 0 { phase += 1 }
        let remaining = 1 - phase
        return remaining * remaining * remaining
    }
}
