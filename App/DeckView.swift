import Analysis
import AudioEngine
import SwiftUI

/// One deck: track info, the dial, performance pads and transport.
struct DeckView: View {
    let deck: Deck
    /// The opposite deck, which SYNC follows.
    let other: Deck
    let tint: Color
    /// Show the zoomed waveform inside the deck. Off where the screen shows
    /// both decks' waveforms together above them.
    var showsWaveform = false
    /// Height of the dial; `nil` lets it take the room that is left.
    var ringHeight: CGFloat?

    @State private var showsLibrary = false

    /// Deck B mirrors deck A, so the tempo faders sit on the inner sides.
    private var mirrored: Bool { deck.index == 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if showsWaveform {
                ScrollingWaveform(deck: deck)
                    .frame(height: 84)
            }
            WaveformOverview(deck: deck, tint: tint)
                .frame(height: 28)
            dialRow
            PerformancePanel(deck: deck, tint: tint)
            DeckTransport(deck: deck, other: other, tint: tint)
                .frame(height: 66)
        }
        .padding(14)
        .neonPanel(tint, mirrored: mirrored)
        .sheet(isPresented: $showsLibrary) {
            LibraryView(target: deck)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(deck.name)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(.black)
                .frame(width: 40, height: 40)
                .background(tint, in: Chamfer(cut: 9))
                .neonGlow(tint, radius: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(deck.title ?? String(localized: "Sin pista"))
                    .font(.system(.headline, design: .rounded))
                    .lineLimit(1)
                if let error = deck.loadError {
                    Text(error).font(.subheadline).foregroundStyle(Neon.red).lineLimit(2)
                } else {
                    Text(deck.artist ?? (deck.hasTrack ? String(localized: "Artista desconocido") : String(localized: "Elige una pista de la biblioteca")))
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

    private var dialRow: some View {
        HStack(alignment: .center, spacing: 12) {
            if mirrored { tempo }
            DeckRing(deck: deck, tint: tint)
                .frame(maxWidth: .infinity)
                .frame(minHeight: ringHeight ?? 170, maxHeight: ringHeight ?? .infinity)
            if !mirrored { tempo }
        }
    }

    private var tempo: some View {
        VStack(spacing: 8) {
            // Pitch-fader convention: pulling down speeds up.
            Fader(
                label: String(localized: "Tempo, deck \(deck.name)"),
                value: Binding(get: { deck.tempoSlider }, set: { deck.setTempoSlider($0) }),
                range: -1...1,
                defaultValue: 0,
                inverted: true,
                tint: tint
            )
            .frame(width: 48)
            .frame(minHeight: 110, maxHeight: 240)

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
}

/// CUE, play, SYNC and key lock for one deck.
struct DeckTransport: View {
    let deck: Deck
    let other: Deck
    let tint: Color

    @State private var isCueHeld = false

    var body: some View {
        HStack(spacing: 8) {
            if deck.index == 1 { sync }
            if deck.index == 0 { cue }
            play
            if deck.index == 1 { cue }
            if deck.index == 0 { sync }
        }
        .opacity(deck.hasTrack ? 1 : 0.4)
        .disabled(!deck.hasTrack)
    }

    /// CUE acts on press and on release, so it uses a gesture instead of a Button.
    private var cue: some View {
        Text("CUE")
            .font(.system(size: 17, weight: .bold))
            .tracking(2)
            .foregroundStyle(Neon.amber)
            .frame(width: 84)
            .frame(maxHeight: .infinity)
            .background(Neon.amber.opacity(isCueHeld ? 0.35 : 0.08), in: Chamfer(cut: 9))
            .overlay(
                Chamfer(cut: 9)
                    .strokeBorder(Neon.amber, lineWidth: 2)
                    .neonGlow(Neon.amber, radius: isCueHeld ? 12 : 4)
            )
            .contentShape(Rectangle())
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
    }

    private var play: some View {
        Button {
            deck.togglePlay()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22))
                Text(deck.isPlaying ? String(localized: "EN EL AIRE") : String(localized: "PLAY"))
                    .font(.system(size: 15, weight: .bold))
                    .tracking(2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(deck.isPlaying ? Color.black : Neon.lime)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Neon.lime.opacity(deck.isPlaying ? 1 : 0.08), in: Chamfer(cut: 9))
            .overlay(BeatEdge(deck: deck))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(deck.isPlaying ? String(localized: "Pausa, deck \(deck.name)") : String(localized: "Reproducir, deck \(deck.name)"))
    }

    private var sync: some View {
        VStack(spacing: 6) {
            Button("SYNC") { deck.sync(to: other) }
                .buttonStyle(.neon)
                .disabled(!deck.canSync(to: other))
                .accessibilityLabel("Sincronizar deck \(deck.name) con deck \(other.name)")

            Toggle(isOn: Binding(get: { deck.keyLockEnabled }, set: { deck.setKeyLock($0) })) {
                Image(systemName: deck.keyLockEnabled ? "lock.fill" : "lock.open")
                    .frame(minWidth: 30)
            }
            .toggleStyle(.neon)
            .accessibilityLabel("Bloqueo de tono, deck \(deck.name)")
        }
        .font(.system(size: 12, weight: .bold))
        .tint(tint)
    }
}

/// The edge of the play button. While the deck plays it flashes on every
/// beat and fades until the next one.
private struct BeatEdge: View {
    let deck: Deck

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !deck.isPlaying)) { _ in
            // Read here, on the main actor.
            let interval = deck.analysis?.beatInterval ?? 0
            let firstBeat = deck.analysis?.firstBeatOffset ?? 0
            let position = deck.livePosition()
            let pulse = Self.pulse(
                isPlaying: deck.isPlaying, position: position, interval: interval, firstBeat: firstBeat
            )
            Chamfer(cut: 9)
                .strokeBorder(Neon.lime, lineWidth: 2)
                .shadow(color: Neon.lime.opacity(0.3 + 0.7 * pulse), radius: 4 + 12 * pulse)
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
