import AudioEngine
import SwiftUI

/// The deck's performance section: hot cue pads, loop and beat-jump controls,
/// or the effect, chosen with the tabs on top.
struct PerformancePanel: View {
    @Environment(MixerEngine.self) private var mixer
    @Environment(StemShowController.self) private var stemShow
    let deck: Deck
    let tint: Color

    private enum Mode: String, CaseIterable {
        case cues = "HOT CUES"
        case loop = "LOOP"
        case effect = "FX"
        case stems = "STEMS"
    }

    @State private var mode = Mode.cues
    @State private var isDeleting = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Sección", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                Toggle(isOn: $isDeleting) {
                    Image(systemName: "trash")
                }
                .toggleStyle(.neon)
                .tint(Neon.red)
                .opacity(mode == .cues ? 1 : 0)
                .disabled(mode != .cues)
                .accessibilityLabel("Borrar hot cues, deck \(deck.name)")
            }

            Group {
                switch mode {
                case .cues: cuePads
                case .loop: loopControls
                case .effect: effectControls
                case .stems: stemControls
                }
            }
            .frame(height: 92)
        }
        .font(.system(size: 13, weight: .semibold))
        .opacity(deck.hasTrack || mode == .effect || mode == .stems ? 1 : 0.4)
    }

    // MARK: - Hot cues

    private var cuePads: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(0..<Deck.hotCueCount, id: \.self) { pad in
                let time = deck.hotCues[pad]
                PadButton(
                    accessibilityLabel: cueLabel(pad, time),
                    color: WaveformRenderer.hotCueColor(pad),
                    isLit: time != nil,
                    onPress: {
                        if isDeleting {
                            deck.clearHotCue(pad)
                        } else {
                            deck.hotCuePressed(pad)
                        }
                    }
                ) {
                    VStack(spacing: 1) {
                        Text("\(pad + 1)").font(.system(size: 15, weight: .bold))
                        Text(time.map(Self.clock) ?? "—").font(.system(size: 10, design: .monospaced))
                    }
                }
                .frame(height: 43)
            }
        }
        .disabled(!deck.hasTrack)
    }

    private func cueLabel(_ pad: Int, _ time: TimeInterval?) -> String {
        let state = time.map { String(localized: "en \(Self.clock($0))") } ?? String(localized: "vacío")
        return String(localized: "Hot cue \(pad + 1), deck \(deck.name), \(state)")
    }

    // MARK: - Loop and beat jump

    private var loopControls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button("IN") { deck.loopIn() }
                    .tint(deck.loopInPoint != nil ? WaveformRenderer.loopColor : tint)
                    .accessibilityLabel("Inicio de loop, deck \(deck.name)")
                Button("OUT") { deck.loopOut() }
                    .disabled(deck.loopInPoint == nil)
                    .accessibilityLabel("Fin de loop, deck \(deck.name)")

                Button { deck.halveLoop() } label: { Text("½") }
                    .accessibilityLabel("Loop a la mitad, deck \(deck.name)")
                PadButton(
                    accessibilityLabel: String(localized: "Loop de \(Self.beats(deck.loopBeats)) tiempos, deck \(deck.name)"),
                    color: WaveformRenderer.loopColor,
                    isLit: deck.isLooping,
                    onPress: { deck.toggleLoop() }
                ) {
                    Label(Self.beats(deck.loopBeats), systemImage: "repeat")
                }
                Button { deck.doubleLoop() } label: { Text("×2") }
                    .accessibilityLabel("Loop al doble, deck \(deck.name)")
            }
            .frame(height: 43)

            HStack(spacing: 6) {
                Button { deck.beatJump(direction: -1) } label: { Image(systemName: "backward.fill") }
                    .accessibilityLabel("Saltar atrás, deck \(deck.name)")
                Menu {
                    ForEach(Deck.beatSizes.filter { $0 >= 1 }, id: \.self) { size in
                        Button(Self.beats(size)) { deck.setBeatJumpBeats(size) }
                    }
                } label: {
                    Text(Self.beats(deck.beatJumpBeats)).frame(minWidth: 28).neonChip()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tamaño del salto, deck \(deck.name)")
                Button { deck.beatJump(direction: 1) } label: { Image(systemName: "forward.fill") }
                    .accessibilityLabel("Saltar adelante, deck \(deck.name)")

                Spacer(minLength: 0)

                Toggle("SLIP", isOn: Binding(get: { deck.slipEnabled }, set: { deck.setSlip($0) }))
                    .toggleStyle(.neon)
                    .accessibilityLabel("Modo slip, deck \(deck.name)")
                Toggle("QUANT", isOn: Binding(get: { deck.quantizeEnabled }, set: { deck.setQuantize($0) }))
                    .toggleStyle(.neon)
                    .accessibilityLabel("Cuantizar al beat, deck \(deck.name)")
            }
            .frame(height: 43)
        }
        .buttonStyle(.neon)
        .tint(tint)
        .disabled(!deck.hasTrack)
    }

    // MARK: - Effect

    private var effectControls: some View {
        HStack(spacing: 12) {
            VStack(spacing: 8) {
                Menu {
                    ForEach(Deck.Effect.allCases, id: \.self) { effect in
                        Button(effect.label) { deck.setEffect(effect) }
                    }
                } label: {
                    Label(deck.effect.label, systemImage: "chevron.up.chevron.down")
                        .frame(minWidth: 96)
                        .neonChip()
                }
                .accessibilityLabel("Efecto, deck \(deck.name)")

                Menu {
                    ForEach(Deck.beatSizes.filter { $0 <= 8 }, id: \.self) { size in
                        Button(Self.beats(size)) { deck.setEffectBeats(size) }
                    }
                } label: {
                    Label(Self.beats(deck.effectBeats), systemImage: "metronome")
                        .frame(minWidth: 96)
                        .neonChip()
                }
                .disabled(!deck.effect.usesBeats)
                .accessibilityLabel("Duración del efecto en tiempos, deck \(deck.name)")
            }
            .buttonStyle(.plain)
            .tint(tint)

            Knob(
                label: String(localized: "CANTIDAD"),
                value: Binding(get: { deck.effectAmount }, set: { deck.setEffectAmount($0) }),
                range: 0...1,
                defaultValue: 0.5,
                tint: tint
            )

            PadButton(
                accessibilityLabel: String(localized: "Efecto \(deck.effect.label), deck \(deck.name)"),
                color: tint,
                isLit: deck.effectEnabled,
                onPress: { deck.setEffectEnabled(!deck.effectEnabled) }
            ) {
                Text(deck.effectEnabled ? String(localized: "ON") : String(localized: "OFF")).font(.system(size: 17, weight: .bold))
            }
            .frame(maxHeight: 70)
        }
    }

    // MARK: - Stems

    @ViewBuilder
    private var stemControls: some View {
        if deck.hasStems {
            HStack(spacing: 10) {
                Knob(
                    label: String(localized: "BATERÍA"),
                    value: Binding(get: { deck.drumsLevel }, set: { deck.setDrumsLevel($0) }),
                    range: 0...1,
                    defaultValue: 1,
                    tint: tint
                )
                Knob(
                    label: String(localized: "BAJO"),
                    value: Binding(get: { deck.bassLevel }, set: { deck.setBassLevel($0) }),
                    range: 0...1,
                    defaultValue: 1,
                    tint: tint
                )
                Knob(
                    label: String(localized: "VOZ"),
                    value: Binding(get: { deck.vocalsLevel }, set: { deck.setVocalsLevel($0) }),
                    range: 0...1,
                    defaultValue: 1,
                    tint: tint
                )
                Knob(
                    label: String(localized: "MÚSICA"),
                    value: Binding(get: { deck.otherLevel }, set: { deck.setOtherLevel($0) }),
                    range: 0...1,
                    defaultValue: 1,
                    tint: tint
                )
                VStack(spacing: 6) {
                    Button("Sin voz") { deck.setStems(drums: 1, bass: 1, vocals: 0, other: 1) }
                    Button("Solo voz") { deck.setStems(drums: 0, bass: 0, vocals: 1, other: 0) }
                }
                VStack(spacing: 6) {
                    Button("Solo batería") { deck.setStems(drums: 1, bass: 0, vocals: 0, other: 0) }
                    Button("Sin batería") { deck.setStems(drums: 0, bass: 1, vocals: 1, other: 1) }
                }
                VStack(spacing: 6) {
                    Button("Karaoke") { stemShow.toggleKaraoke(on: deck) }
                        .tint(stemShow.karaokeDeck == deck.index ? Neon.lime : tint)
                        .accessibilityHint("Quita la voz y muestra la letra en la pantalla y en los móviles")
                    Button("Mashup") { stemShow.toggleMashup(voiceFrom: deck) }
                        .tint(stemShow.mashupVoiceDeck == deck.index ? Neon.lime : tint)
                        .disabled(!stemShow.canMash(voiceFrom: deck))
                        .accessibilityHint("Pone la voz de este deck sobre la música del otro")
                }
                VStack(spacing: 6) {
                    Button("Todo") { deck.resetStems() }
                    // How the track was split and how long it took: worth
                    // knowing when choosing between the two ways.
                    if let note = stemShow.note, stemShow.karaokeDeck == deck.index || stemShow.mashupVoiceDeck == deck.index {
                        Text(note)
                            .font(.system(size: 9))
                            .foregroundStyle(Neon.amber)
                            .lineLimit(3)
                            .frame(maxWidth: 150)
                    } else {
                        Text(stemsNote)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.neon)
            .tint(tint)
        } else if deck.isSeparatingStems {
            HStack(spacing: 10) {
                ProgressView()
                Text("Separando batería, bajo y voz… La pista ya se puede tocar.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(spacing: 6) {
                Toggle("Separar batería, bajo y voz al cargar", isOn: Binding(
                    get: { mixer.preparesStems },
                    set: { mixer.setPreparesStems($0) }
                ))
                Toggle("Separar con inteligencia artificial", isOn: Binding(
                    get: { mixer.usesStemModel },
                    set: { mixer.setUsesStemModel($0) }
                ))
                .disabled(!mixer.preparesStems)
                Text(mixer.preparesStems
                    ? String(localized: "Vuelve a cargar la pista para separarla. Suena al instante y las partes llegan unos segundos después.")
                    : String(localized: "Con inteligencia artificial las voces salen limpias, pero separar cada pista tarda más y usa más memoria. Sin ella es rápido y la voz es aproximada."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var stemsNote: String {
        let seconds = "\(Int(deck.stemSeconds.rounded())) s"
        return deck.stemsFromModel ? String(localized: "IA · \(seconds)") : String(localized: "Básica · \(seconds)")
    }

    // MARK: - Formatting

    /// "1/4", "2", "16"…
    private static func beats(_ value: Double) -> String {
        value < 1 ? "1/\(Int((1 / value).rounded()))" : "\(Int(value))"
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
