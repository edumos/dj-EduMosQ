import Analysis
import AudioEngine
import MusicLibrary
import SwiftUI

/// Main screen. Wide and tall enough (iPad, landscape): the copilot, both
/// waveforms together, then deck A, mixer and deck B side by side; or, in
/// performance mode, just the two dials. Otherwise (iPhone, iPad in portrait
/// or split view) one section at a time, with the crossfader and both play
/// buttons always at hand.
struct MixScreen: View {
    @Environment(MixerEngine.self) private var mixer
    @Environment(LibraryModel.self) private var library
    @Environment(ControllerCoordinator.self) private var controllers
    @Environment(AutomixController.self) private var automix
    @Environment(StageController.self) private var stage
    @Environment(GuestController.self) private var guests
    @Environment(ChorusController.self) private var chorus
    @Environment(SessionController.self) private var sessions
    @State private var showsEngineStatus = false
    @State private var showsSampler = false
    @State private var showsEqualizer = false
    @State private var showsCoach = false
    @State private var showsLibrary = false
    @State private var showsStage = false
    @State private var showsManual = false
    @State private var showsNightPlan = false
    @State private var showsSetAgent = false
    /// The step of the welcome tour on screen; nil when it is not running.
    @State private var tourStep: Int?
    @AppStorage("hasSeenTour") private var hasSeenTour = false
    /// Only the dials, the waveforms and the copilot: to be read from a
    /// distance, and to look good on video.
    @AppStorage("performanceMode") private var performanceMode = false

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let sideBySide = proxy.size.width >= 900 && proxy.size.height >= 690

                Group {
                    if sideBySide, performanceMode {
                        StageMix()
                    } else if sideBySide {
                        WideMix(isShort: proxy.size.height < 800)
                    } else {
                        CompactMix()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            // Over the decks only: the tour points at the bar underneath.
            .overlay { TourCard(index: $tourStep) }
            // Where the labelled buttons do not fit (a phone), icons only.
            ViewThatFits(in: .horizontal) {
                bottomBar
                bottomBar.labelStyle(.iconOnly)
            }
        }
        .background(ClubBackdrop())
        .overlay(alignment: .top) { browseSelection }
        .overlay(alignment: .top) { ReplayBanner() }
        .overlay(alignment: .top) { SafetyBanner() }
        .sheet(isPresented: $showsEngineStatus) {
            EngineStatusView()
        }
        .sheet(isPresented: $showsLibrary) {
            // Tapping a track loads it on the deck that is free.
            LibraryView(target: mixer.decks.first(where: { !$0.isPlaying }) ?? mixer.decks[0])
        }
        .sheet(isPresented: $showsStage) {
            StageControlView()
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
        .sheet(isPresented: $showsManual) {
            ManualSheet()
        }
        .sheet(isPresented: $showsNightPlan) {
            NightPlanView()
        }
        .sheet(isPresented: $showsSetAgent) {
            SetAgentView()
        }
        .task { mixer.start() }
        .onAppear {
            if !hasSeenTour { tourStep = 0 }
        }
        .onChange(of: tourStep) {
            if tourStep == nil { hasSeenTour = true }
        }
        .onChange(of: hasSeenTour) {
            // Asked for again from the settings.
            if !hasSeenTour {
                showsEngineStatus = false
                tourStep = 0
            }
        }
        .animation(.easeOut(duration: 0.2), value: tourStep)
    }

    private var equalizerIsShaping: Bool {
        mixer.graphicEQEnabled && mixer.graphicEQ.contains(where: { $0 != 0 })
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                showsLibrary = true
            } label: {
                Label("Biblioteca", systemImage: "music.note.list")
            }
            .tourSpot(.library, step: tourStep)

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
                    mixer.recorder.isRecording ? Self.clock(mixer.recorder.elapsed) : String(localized: "REC"),
                    systemImage: mixer.recorder.isRecording ? "stop.circle.fill" : "record.circle"
                )
                .monospacedDigit()
            }
            .tint(Neon.red)
            .accessibilityLabel(mixer.recorder.isRecording ? String(localized: "Detener la grabación") : String(localized: "Grabar la mezcla"))

            automixMenu
                .tourSpot(.automix, step: tourStep)
            Button {
                showsCoach = true
            } label: {
                Label("Aprender", systemImage: "graduationcap.fill")
            }

            if let error = mixer.recorder.lastError {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(1)
            }

            if automix.isRunning, automix.setEnergies.count > 1 {
                SetArcView(energies: automix.setEnergies, current: automix.setPosition)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Spacer(minLength: 0)
            }

            Toggle(isOn: $performanceMode) {
                Label("Actuación", systemImage: "viewfinder")
            }
            .toggleStyle(.neon)
            .tint(Neon.lime)
            .accessibilityLabel("Modo actuación")

            chorusMenu

            Button {
                showsStage = true
            } label: {
                Label("Pantalla", systemImage: "tv")
            }
            .tint(stage.isExternalConnected ? Neon.lime : nil)
            .overlay(alignment: .topTrailing) {
                // Requests and messages from the guests that nobody has looked at.
                if guests.pendingCount > 0 {
                    Text(guests.pendingCount > 99 ? "99+" : "\(guests.pendingCount)")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Neon.amber, in: Capsule())
                        .offset(x: 6, y: -6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .tourSpot(.stage, step: tourStep)
            .accessibilityLabel("Pantalla del evento")
            .accessibilityValue(guests.pendingCount > 0 ? String(localized: "\(guests.pendingCount) de invitados sin atender") : "")

            Button {
                showsEngineStatus = true
            } label: {
                Image(systemName: mixer.isRunning ? "gearshape.fill" : "exclamationmark.triangle.fill")
            }
            .tint(mixer.isRunning ? Neon.ice : Neon.red)
            .tourSpot(.settings, step: tourStep)
            .accessibilityLabel("Ajustes y estado del motor de audio")

            Button {
                showsManual = true
            } label: {
                Image(systemName: "questionmark")
            }
            .tourSpot(.help, step: tourStep)
            .accessibilityLabel("Manual")
        }
        .buttonStyle(.neon)
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(height: 52)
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
                Text("Próxima mezcla: \(CopilotMessage.describe(plan))")
            }
            Button("Pide un set…", systemImage: "text.bubble") { showsSetAgent = true }
            Button("Plan de la noche…", systemImage: "calendar.badge.clock") { showsNightPlan = true }
            Section("Modo DJ") {
                Toggle("Mezclar como un DJ", isOn: $automix.mixesLikeDJ)
                Toggle("Variar las técnicas de mezcla", isOn: $automix.usesRepertoire)
                    .disabled(!automix.mixesLikeDJ || (automix.mixesLikeMe && sessions.taste != nil))
                Toggle("Sonidos de transición", isOn: $automix.playsSounds)
                    .disabled(!automix.mixesLikeDJ)
                Toggle("Ordenar por tempo, tonalidad y energía", isOn: $automix.plansOrder)
            }
            Section {
                Toggle("Mezclar como yo", isOn: $automix.mixesLikeMe)
                    .disabled(sessions.taste == nil || !automix.mixesLikeDJ)
                if let taste = sessions.taste {
                    Text("Aprendido de \(taste.transitions) mezclas tuyas grabadas")
                    if let beats = taste.blendBeats {
                        Text("Mezclas de \(beats) tiempos")
                    }
                    Text(taste.swapsBass ? String(localized: "Cambias los graves") : String(localized: "No tocas los graves"))
                    if taste.filtersOut {
                        Text("Sacas la pista con filtro")
                    }
                } else {
                    Text("Graba con REC al menos tres mezclas hechas a mano para que aprenda tu estilo.")
                }
            } header: {
                Text("Tu estilo")
            }
            Section(automix.mixesLikeDJ ? String(localized: "Cuando no se puede mezclar al compás") : String(localized: "Fundido sencillo")) {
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

    /// "El coro es tuyo": a tap pulls the music back so the crowd sings.
    private var chorusMenu: some View {
        Menu {
            if chorus.isActive {
                Button("Cancelar el coro", systemImage: "xmark.circle", role: .destructive) { chorus.cancel() }
            } else {
                Button("Coro: cantan todos", systemImage: "music.mic") { chorus.start(duel: false) }
                Button("Duelo de coros", systemImage: "person.2.fill") { chorus.start(duel: true) }
            }
            if let record = chorus.record {
                Section("Récord de la noche") {
                    Text("\(record.score) · \(record.title)")
                }
            }
            if let problem = chorus.problem {
                Section { Text(problem) }
            }
        } label: {
            Label("Coro", systemImage: "music.mic")
                .neonChip(isOn: chorus.isActive)
        } primaryAction: {
            if chorus.isActive { chorus.cancel() } else { chorus.start(duel: false) }
        }
        .buttonStyle(.plain)
        .tint(chorus.isActive ? Neon.magenta : nil)
        .accessibilityLabel(chorus.isActive ? String(localized: "Cancelar el coro") : String(localized: "Coro: bajar la música para que cante el público"))
    }

    /// What the controller's browse knob has selected, shown while it turns.
    @ViewBuilder
    private var browseSelection: some View {
        if controllers.showsBrowseSelection, let track = library.browseTrack {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list")
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(.headline).lineLimit(1)
                    Text(track.artist ?? String(localized: "Artista desconocido")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
}

/// Both decks' zoomed waveforms, one above the other, so the beats and
/// phrases of the two tracks can be lined up by eye.
private struct StackedWaveforms: View {
    @Environment(MixerEngine.self) private var mixer
    let height: CGFloat

    var body: some View {
        VStack(spacing: 4) {
            row(mixer.decks[0], tint: DeckTint.a)
            row(mixer.decks[1], tint: DeckTint.b)
        }
    }

    private func row(_ deck: Deck, tint: Color) -> some View {
        ScrollingWaveform(deck: deck)
            .frame(height: height)
            .overlay(alignment: .topLeading) {
                Text(deck.name)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .allowsHitTesting(false)
            }
    }
}

/// Layout for a wide, tall screen: everything at once.
private struct WideMix: View {
    @Environment(MixerEngine.self) private var mixer
    /// Less height than a large iPad: tighter waveforms and mixer.
    let isShort: Bool

    var body: some View {
        VStack(spacing: 8) {
            CopilotBar()
            StackedWaveforms(height: isShort ? 50 : 66)
            HStack(alignment: .top, spacing: 10) {
                DeckView(deck: mixer.decks[0], other: mixer.decks[1], tint: DeckTint.a)
                MixerView(dense: isShort).fixedSize(horizontal: true, vertical: false)
                DeckView(deck: mixer.decks[1], other: mixer.decks[0], tint: DeckTint.b)
            }
        }
        .padding(10)
    }
}

/// Performance mode: the two dials as large as they fit, the waveforms, the
/// copilot and the controls a set cannot do without.
private struct StageMix: View {
    @Environment(MixerEngine.self) private var mixer

    var body: some View {
        VStack(spacing: 10) {
            CopilotBar()
            StackedWaveforms(height: 84)
            HStack(alignment: .top, spacing: 12) {
                stage(mixer.decks[0], other: mixer.decks[1], tint: DeckTint.a)
                stage(mixer.decks[1], other: mixer.decks[0], tint: DeckTint.b)
            }
            HStack(spacing: 12) {
                Text("A").font(.system(size: 14, weight: .heavy)).foregroundStyle(DeckTint.a)
                Fader(
                    label: String(localized: "Crossfader"),
                    value: Binding(get: { mixer.crossfader }, set: { mixer.setCrossfader($0) }),
                    range: -1...1,
                    defaultValue: 0,
                    axis: .horizontal
                )
                .frame(height: 44)
                Text("B").font(.system(size: 14, weight: .heavy)).foregroundStyle(DeckTint.b)
            }
            .padding(.horizontal, 8)
        }
        .padding(12)
    }

    private func stage(_ deck: Deck, other: Deck, tint: Color) -> some View {
        VStack(spacing: 10) {
            Text(deck.title ?? String(localized: "Sin pista"))
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: deck.index == 0 ? .leading : .trailing)
            DeckRing(deck: deck, tint: tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            DeckTransport(deck: deck, other: other, tint: tint)
                .frame(height: 66)
        }
        .padding(14)
        .neonPanel(tint, mirrored: deck.index == 1)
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
            CopilotBar()
            Picker("Sección", selection: $page) {
                Text("Deck A").tag(Page.deckA)
                Text("Mezclador").tag(Page.mixer)
                Text("Deck B").tag(Page.deckB)
            }
            .pickerStyle(.segmented)

            ScrollView {
                switch page {
                case .deckA:
                    DeckView(
                        deck: mixer.decks[0], other: mixer.decks[1], tint: DeckTint.a,
                        showsWaveform: true, ringHeight: 250
                    )
                case .mixer:
                    MixerView().frame(height: 600)
                case .deckB:
                    DeckView(
                        deck: mixer.decks[1], other: mixer.decks[0], tint: DeckTint.b,
                        showsWaveform: true, ringHeight: 250
                    )
                }
            }

            // Always reachable, whichever section is showing.
            HStack(spacing: 12) {
                playButton(mixer.decks[0], tint: DeckTint.a)
                Fader(
                    label: String(localized: "Crossfader"),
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
        .accessibilityLabel(deck.isPlaying ? String(localized: "Pausa, deck \(deck.name)") : String(localized: "Reproducir, deck \(deck.name)"))
    }
}
