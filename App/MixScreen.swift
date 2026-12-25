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
    @Environment(AutomixController.self) private var automix
    @State private var showsEngineStatus = false
    @State private var showsSampler = false
    @State private var showsEqualizer = false
    @State private var showsCoach = false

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
            // Where the labelled buttons do not fit (a phone), icons only.
            ViewThatFits(in: .horizontal) {
                bottomBar
                bottomBar.labelStyle(.iconOnly)
            }
        }
        .background(ClubBackdrop())
        .overlay(alignment: .top) { browseSelection }
        .overlay(alignment: .top) { ReplayBanner() }
        .sheet(isPresented: $showsEngineStatus) {
            EngineStatusView()
        }
        .sheet(isPresented: $showsSampler) {
            SamplerView()
                .presentationDetents([.height(300)])
                // The decks stay usable while the pads are showing.
                .presentationBackgroundInteraction(.enabled)
        }
        .sheet(isPresented: $showsEqualizer) {
            GraphicEQView()
                .presentationDetents([.height(380)])
                // The decks stay usable while the equaliser is showing.
                .presentationBackgroundInteraction(.enabled)
        }
        .sheet(isPresented: $showsCoach) {
            CoachView()
                .presentationDetents([.height(250)])
                // The exercises are done on the decks behind the sheet.
                .presentationBackgroundInteraction(.enabled)
        }
        .task { mixer.start() }
    }

    private var equalizerIsShaping: Bool {
        mixer.graphicEQEnabled && mixer.graphicEQ.contains(where: { $0 != 0 })
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                showsSampler = true
            } label: {
                Label("Sampler", systemImage: "square.grid.2x2.fill")
            }

            Button {
                showsEqualizer = true
            } label: {
                Label("EQ", systemImage: "slider.vertical.3")
            }
            .tint(equalizerIsShaping ? Neon.amber : nil)
            .accessibilityLabel("Ecualizador gráfico del máster")

            Button {
                mixer.toggleRecording()
            } label: {
                Label(
                    mixer.recorder.isRecording ? Self.clock(mixer.recorder.elapsed) : "REC",
                    systemImage: mixer.recorder.isRecording ? "stop.circle.fill" : "record.circle"
                )
                .monospacedDigit()
            }
            .tint(Neon.red)
            .accessibilityLabel(mixer.recorder.isRecording ? "Detener la grabación" : "Grabar la mezcla")

            automixMenu
            TransitionButton()
            Button {
                showsCoach = true
            } label: {
                Label("Aprender", systemImage: "graduationcap.fill")
            }

            if let error = mixer.recorder.lastError {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(1)
            }

            Spacer(minLength: 0)

            Button {
                showsEngineStatus = true
            } label: {
                Image(systemName: mixer.isRunning ? "gearshape.fill" : "exclamationmark.triangle.fill")
            }
            .tint(mixer.isRunning ? Neon.ice : Neon.red)
            .accessibilityLabel("Ajustes y estado del motor de audio")
        }
        .buttonStyle(.neon)
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(alignment: .top) {
            // A line of light where the booth meets the bar.
            LinearGradient(
                colors: [Neon.cyan, Neon.violet, Neon.magenta], startPoint: .leading, endPoint: .trailing
            )
            .frame(height: 1)
            .opacity(0.55)
        }
    }

    private var automixMenu: some View {
        @Bindable var automix = automix
        return Menu {
            if automix.isRunning {
                Section("Siguiente: \(automix.upNext?.title ?? "nada más en la cola")") {
                    Button("Pasar a la siguiente", systemImage: "forward.end.fill") { automix.skip() }
                    Button("Detener automix", systemImage: "stop.fill", role: .destructive) { automix.stop() }
                }
            } else {
                Text("Para empezar, abre la biblioteca y elige Automix en la lista que quieras.")
            }
            if automix.isRunning, let plan = automix.plan {
                Text("Próxima mezcla: \(Self.describe(plan))")
            }
            Section("Modo DJ") {
                Toggle("Mezclar como un DJ", isOn: $automix.mixesLikeDJ)
                Toggle("Ordenar por tempo, tonalidad y energía", isOn: $automix.plansOrder)
            }
            Section(automix.mixesLikeDJ ? "Cuando no se puede mezclar al compás" : "Fundido sencillo") {
                Picker("Duración de la mezcla", selection: $automix.transitionSeconds) {
                    ForEach([4.0, 8.0, 16.0, 32.0], id: \.self) { Text("\(Int($0)) s").tag($0) }
                }
                if !automix.mixesLikeDJ {
                    Toggle("Igualar tempo y compás", isOn: $automix.matchesTempo)
                }
                if !automix.plansOrder {
                    Toggle("Orden aleatorio", isOn: $automix.shuffles)
                }
            }
        } label: {
            Label("Automix", systemImage: automix.isRunning ? "wand.and.stars" : "wand.and.stars.inverse")
                .neonChip(isOn: automix.isRunning)
        }
        .buttonStyle(.plain)
        .tint(automix.isRunning ? Neon.lime : nil)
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
            .background(Neon.panelTop, in: Capsule())
            .overlay(Capsule().strokeBorder(Neon.violet.opacity(0.7), lineWidth: 1))
            .neonGlow(Neon.violet, radius: 10)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds)
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }

    private static func describe(_ plan: MixPlan) -> String {
        switch plan.style {
        case .stemSwap: "cambio de melodías, \(plan.lengthBeats) tiempos"
        case .bassSwap: "cambio de graves, \(plan.lengthBeats) tiempos"
        case .filterFade: "fundido con filtro, \(Int(plan.lengthSeconds.rounded())) s"
        }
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
        .buttonStyle(.neon)
        .tint(tint)
        .disabled(!deck.hasTrack)
        .accessibilityLabel(deck.isPlaying ? "Pausa, deck \(deck.name)" : "Reproducir, deck \(deck.name)")
    }
}
