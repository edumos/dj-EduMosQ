import Analysis
import AudioEngine
import MusicLibrary
import SwiftUI

/// Main screen. Wide and tall enough (iPad, landscape): deck A, mixer and
/// deck B side by side. Otherwise (iPhone, iPad in portrait or split view) one
/// section at a time, with the crossfader and both play buttons always at hand.
struct MixScreen: View {
    @Environment(MixerEngine.self) private var mixer
    @Environment(LibraryModel.self) private var library
    @Environment(ControllerCoordinator.self) private var controllers
    @State private var showsEngineStatus = false
    @State private var showsSampler = false

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let sideBySide = proxy.size.width >= 900 && proxy.size.height >= 700

                Group {
                    if sideBySide {
                        HStack(alignment: .top, spacing: 12) {
                            DeckView(deck: mixer.decks[0], other: mixer.decks[1], tint: DeckTint.a)
                            MixerView().fixedSize(horizontal: true, vertical: false)
                            DeckView(deck: mixer.decks[1], other: mixer.decks[0], tint: DeckTint.b)
                        }
                        .padding(12)
                    } else {
                        CompactMix()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) { browseSelection }
        .sheet(isPresented: $showsEngineStatus) {
            EngineStatusView()
        }
        .sheet(isPresented: $showsSampler) {
            SamplerView()
                .presentationDetents([.height(300)])
                // The decks stay usable while the pads are showing.
                .presentationBackgroundInteraction(.enabled)
        }
        .task { mixer.start() }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                showsSampler = true
            } label: {
                Label("Sampler", systemImage: "square.grid.2x2.fill")
            }

            Button {
                mixer.toggleRecording()
            } label: {
                Label(
                    mixer.recorder.isRecording ? Self.clock(mixer.recorder.elapsed) : "REC",
                    systemImage: mixer.recorder.isRecording ? "stop.circle.fill" : "record.circle"
                )
                .monospacedDigit()
            }
            .tint(.red)
            .accessibilityLabel(mixer.recorder.isRecording ? "Detener la grabación" : "Grabar la mezcla")

            if let error = mixer.recorder.lastError {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(1)
            }

            Spacer(minLength: 0)

            Button {
                showsEngineStatus = true
            } label: {
                Image(systemName: mixer.isRunning ? "gearshape.fill" : "exclamationmark.triangle.fill")
            }
            .tint(mixer.isRunning ? Color.secondary : Color.red)
            .accessibilityLabel("Ajustes y estado del motor de audio")
        }
        .buttonStyle(.bordered)
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    /// What the controller's browse knob has selected, shown while it turns.
    @ViewBuilder
    private var browseSelection: some View {
        if controllers.showsBrowseSelection, let track = library.browseTrack {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list")
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(.headline).lineLimit(1)
                    Text(track.artist ?? "Artista desconocido").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let bpm = track.analysis?.bpm {
                    Text(String(format: "%.0f", bpm)).font(.system(.callout, design: .monospaced))
                }
                if let key = track.analysis?.key {
                    Text(key.camelot).font(.system(.callout, design: .monospaced))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(white: 0.2), in: Capsule())
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds)
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }
}

/// Layout for narrow or short screens: one section at a time.
private struct CompactMix: View {
    @Environment(MixerEngine.self) private var mixer

    private enum Page: Hashable {
        case deckA, mixer, deckB
    }

    @State private var page = Page.deckA

    var body: some View {
        VStack(spacing: 8) {
            Picker("Sección", selection: $page) {
                Text("Deck A").tag(Page.deckA)
                Text("Mezclador").tag(Page.mixer)
                Text("Deck B").tag(Page.deckB)
            }
            .pickerStyle(.segmented)

            ScrollView {
                switch page {
                case .deckA:
                    DeckView(deck: mixer.decks[0], other: mixer.decks[1], tint: DeckTint.a)
                case .mixer:
                    MixerView().frame(height: 600)
                case .deckB:
                    DeckView(deck: mixer.decks[1], other: mixer.decks[0], tint: DeckTint.b)
                }
            }

            // Always reachable, whichever section is showing.
            HStack(spacing: 12) {
                playButton(mixer.decks[0], tint: DeckTint.a)
                Fader(
                    label: "Crossfader",
                    value: Binding(get: { mixer.crossfader }, set: { mixer.setCrossfader($0) }),
                    range: -1...1,
                    defaultValue: 0,
                    axis: .horizontal
                )
                .frame(height: 40)
                playButton(mixer.decks[1], tint: DeckTint.b)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func playButton(_ deck: Deck, tint: Color) -> some View {
        Button {
            deck.togglePlay()
        } label: {
            Label(deck.name, systemImage: deck.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .bold))
                .frame(width: 64, height: 40)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .disabled(!deck.hasTrack)
        .accessibilityLabel(deck.isPlaying ? "Pausa, deck \(deck.name)" : "Reproducir, deck \(deck.name)")
    }
}
