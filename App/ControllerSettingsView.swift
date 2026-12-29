import Controllers
import SwiftUI

/// MIDI controller settings: what is connected, and which control does what.
/// Tap a function and move a control to assign it.
struct ControllerSettingsView: View {
    @Environment(ControllerCoordinator.self) private var controllers
    @State private var showsWizard = false
    @State private var isConfirmingClear = false

    var body: some View {
        HUDForm {
            Section {
                if !controllers.isAvailable {
                    Text("MIDI no está disponible en este dispositivo.").foregroundStyle(.red)
                } else if controllers.deviceNames.isEmpty {
                    Text("No hay ningún controlador conectado.").foregroundStyle(.secondary)
                } else {
                    ForEach(controllers.deviceNames, id: \.self) { Text($0) }
                }
            } header: {
                HUDHeader("Dispositivos")
            }

            Section {
                Text(controllers.lastInput ?? String(localized: "Pulsa o mueve un control."))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(controllers.lastInput == nil ? .secondary : .primary)
            } header: {
                HUDHeader("Lo último que mandó el controlador")
            } footer: {
                Text("Sirve para comprobar que un botón llega a la app y a qué función va.")
            }

            Section {
                LabeledContent("Mapeo", value: controllers.mapping.name)
                if controllers.isUntested {
                    Label("Mapeo sin probar en la controladora real. Compruébalo antes de una fiesta.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Neon.amber)
                } else if controllers.mapping.isEmpty {
                    Label("Esta controladora no tiene mapeo todavía. Usa el asistente o elige uno listo.", systemImage: "wand.and.stars")
                        .font(.footnote)
                        .foregroundStyle(Neon.amber)
                }
                Button("Asistente: mapear paso a paso", systemImage: "wand.and.stars") { showsWizard = true }
                Menu {
                    ForEach(ControllerPreset.all) { preset in
                        Button(preset.isTested ? preset.name : String(localized: "\(preset.name) (sin probar)")) {
                            controllers.use(preset)
                        }
                    }
                } label: {
                    Label("Usar un mapeo listo", systemImage: "list.bullet")
                }
                if let preset = controllers.preset {
                    Button("Restaurar el mapeo de \(preset.name)") { controllers.restorePreset() }
                }
                Button("Borrar todo el mapeo", systemImage: "trash", role: .destructive) { isConfirmingClear = true }
            } header: {
                HUDHeader("Mapeo")
            } footer: {
                Text("Cada controladora guarda su propio mapeo y la app lo elige sola al conectarla. Para cambiar un control, toca una función de la lista y luego mueve o pulsa el control. Desliza una fila para quitarla o para invertir un fader.")
            }

            Section {
                Button {
                    if controllers.isLearningShift { controllers.cancelLearning() } else { controllers.beginLearningShift() }
                } label: {
                    LabeledContent("Botón SHIFT") {
                        Text(shiftText)
                            .foregroundStyle(controllers.isLearningShift ? Color.orange : Color.secondary)
                    }
                }
                .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recorrido del plato al hacer scratch")
                    Slider(
                        value: Binding(
                            get: { controllers.mapping.jogSecondsPerStep * 1000 },
                            set: { controllers.setJogSecondsPerStep($0 / 1000) }
                        ),
                        in: 1...20
                    )
                    .tint(Neon.cyan)
                }
            } header: {
                HUDHeader("Ajustes de la controladora")
            } footer: {
                Text("SHIFT: solo hace falta en las controladoras que dejan esa tecla a la app. Con SHIFT asignado, lo que aprendas manteniéndolo pulsado queda como segunda función. Plato: súbelo si la pista se mueve menos que tu mano, bájalo si se mueve más.")
            }

            Section {
                ForEach(Self.mixerFunctions, id: \.self) { row(ControlBinding($0)) }
            } header: {
                HUDHeader("Mezclador")
            }
            ForEach(0..<2, id: \.self) { deck in
                Section {
                    ForEach(Self.deckFunctions, id: \.self) { row(ControlBinding($0, deck: deck)) }
                } header: {
                    HUDHeader("Deck \(deck == 0 ? "A" : "B")")
                }
            }
        }
        .sheet(isPresented: $showsWizard) { ControllerWizard() }
        .confirmationDialog("¿Borrar todo el mapeo de esta controladora?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("Borrar todo", role: .destructive) { controllers.clearMapping() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Ningún control hará nada hasta que lo asignes de nuevo o elijas un mapeo listo.")
        }
        .navigationTitle("Controlador MIDI")
        .manualHelp("controladora")
        .onAppear { controllers.isMonitoring = true }
        .onDisappear {
            controllers.cancelLearning()
            controllers.isMonitoring = false
        }
    }

    private var shiftText: String {
        if controllers.isLearningShift { return String(localized: "Pulsa SHIFT…") }
        let shifts = controllers.mapping.shiftControls
        return shifts.first.map { shifts.count > 1 ? "\($0.label) +\(shifts.count - 1)" : $0.label }
            ?? String(localized: "Sin asignar")
    }

    private func controlText(_ binding: ControlBinding) -> String {
        guard let control = controllers.mapping.control(for: binding) else { return String(localized: "Sin asignar") }
        var text = control.label
        if controllers.mapping.needsShift(for: binding) { text = "SHIFT + " + text }
        if controllers.mapping.isInverted(binding) { text += " ⇅" }
        return text
    }

    private func row(_ binding: ControlBinding) -> some View {
        let isLearning = controllers.learning == binding
        let control = controllers.mapping.control(for: binding)
        return Button {
            if isLearning { controllers.cancelLearning() } else { controllers.beginLearning(binding) }
        } label: {
            LabeledContent(Self.label(binding.function)) {
                Text(isLearning ? String(localized: "Mueve el control…") : controlText(binding))
                    .foregroundStyle(isLearning ? Color.orange : Color.secondary)
            }
        }
        .foregroundStyle(.primary)
        .swipeActions {
            if control != nil {
                Button("Quitar", role: .destructive) { controllers.clear(binding) }
                if binding.function.kind != .button {
                    Button("Invertir") { controllers.invert(binding) }.tint(Neon.violet)
                }
            }
        }
    }

    // Pads are left out: they come in sets and are set up by the preset.
    private static let mixerFunctions: [ControlFunction] = [
        .crossfader, .masterVolume, .phonesVolume, .cueMix, .browse, .record,
    ]
    private static let deckFunctions: [ControlFunction] = [
        .play, .cue, .sync, .headphoneCue, .load, .volume, .trim, .eqHigh, .eqMid, .eqLow, .filter,
        .tempo, .keyLock, .jogTouch, .jogScratch, .jogBend, .loopIn, .loopOut, .loopToggle,
        .loopHalve, .loopDouble, .beatJumpBack, .beatJumpForward, .slip, .quantize, .effectToggle,
        .effectAmount,
    ]

    static func label(_ function: ControlFunction) -> String {
        switch function {
        case .play: String(localized: "Reproducir / pausa")
        case .cue: String(localized: "Cue")
        case .sync: String(localized: "Sync")
        case .headphoneCue: String(localized: "Pre-escucha en auriculares")
        case .load: String(localized: "Cargar la pista seleccionada")
        case .slip: String(localized: "Slip")
        case .quantize: String(localized: "Cuantizar")
        case .keyLock: String(localized: "Key lock")
        case .loopIn: String(localized: "Loop in")
        case .loopOut: String(localized: "Loop out")
        case .loopToggle: String(localized: "Loop automático")
        case .loopHalve: String(localized: "Loop a la mitad")
        case .loopDouble: String(localized: "Loop al doble")
        case .beatJumpBack: String(localized: "Salto atrás")
        case .beatJumpForward: String(localized: "Salto adelante")
        case .effectToggle: String(localized: "Efecto sí / no")
        case .jogTouch: String(localized: "Plato: tocar")
        case .hotCue: String(localized: "Hot cue")
        case .clearHotCue: String(localized: "Borrar hot cue")
        case .loopRoll: String(localized: "Loop roll")
        case .volume: String(localized: "Volumen")
        case .trim: String(localized: "Ganancia")
        case .eqLow: String(localized: "EQ graves")
        case .eqMid: String(localized: "EQ medios")
        case .eqHigh: String(localized: "EQ agudos")
        case .filter: String(localized: "Filtro")
        case .tempo: String(localized: "Tempo")
        case .effectAmount: String(localized: "Cantidad de efecto")
        case .jogScratch: String(localized: "Plato: girar (scratch)")
        case .jogBend: String(localized: "Plato: borde (empujar)")
        case .crossfader: String(localized: "Crossfader")
        case .masterVolume: String(localized: "Volumen máster")
        case .phonesVolume: String(localized: "Volumen de auriculares")
        case .cueMix: String(localized: "Mezcla cue / máster")
        case .browse: String(localized: "Explorar la biblioteca")
        case .samplerPad: String(localized: "Pad del sampler")
        case .samplerStop: String(localized: "Parar pad del sampler")
        case .record: String(localized: "Grabar")
        }
    }
}

/// Maps a controller by asking for one control at a time.
struct ControllerWizard: View {
    @Environment(ControllerCoordinator.self) private var controllers
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var done = 0

    /// What is asked for, in the order a hand would find it on the controller.
    private static let steps: [ControlBinding] = {
        var steps: [ControlBinding] = []
        let perDeck: [ControlFunction] = [
            .play, .cue, .sync, .headphoneCue, .load, .volume, .eqHigh, .eqMid, .eqLow, .filter, .trim,
            .tempo, .jogTouch, .jogScratch, .jogBend,
        ]
        for deck in 0..<2 {
            steps += perDeck.map { ControlBinding($0, deck: deck) }
            steps += (0..<8).map { ControlBinding(.hotCue, deck: deck, parameter: Double($0)) }
        }
        steps += [ControlBinding(.crossfader), ControlBinding(.browse), ControlBinding(.masterVolume)]
        return steps
    }()

    private var current: ControlBinding? {
        Self.steps.indices.contains(step) ? Self.steps[step] : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                if let current {
                    Text("Paso \(step + 1) de \(Self.steps.count)")
                        .hudLabel()
                    Text(Self.place(of: current))
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(current.deck == 1 ? Neon.magenta : Neon.cyan)
                    Text(Self.name(of: current))
                        .font(.system(size: 30, weight: .heavy))
                        .multilineTextAlignment(.center)
                    Text(Self.instruction(for: current))
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(step), total: Double(Self.steps.count))
                        .tint(Neon.lime)
                        .frame(maxWidth: 420)
                    HStack(spacing: 14) {
                        Button("Atrás", systemImage: "chevron.left") { go(to: step - 1) }
                            .disabled(step == 0)
                        Button("Mi controladora no lo tiene", systemImage: "forward") { go(to: step + 1) }
                    }
                    .buttonStyle(.neon)
                    .tint(Neon.ice)
                } else {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(Neon.lime)
                    Text("Controladora mapeada")
                        .font(.system(size: 30, weight: .heavy))
                    Text("Se asignaron \(String(done)) controles. Pruébalos con una canción antes de una fiesta; cualquiera se puede cambiar después en la lista.")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("Listo") { dismiss() }
                        .buttonStyle(.neon)
                        .tint(Neon.lime)
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ClubBackdrop().ignoresSafeArea() }
            .navigationTitle("Asistente de mapeo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { go(to: 0) }
        .onDisappear { controllers.cancelLearning() }
        // The coordinator stops learning when the control arrives: on to the next.
        .onChange(of: controllers.learning) { _, learning in
            guard learning == nil, current != nil else { return }
            done += 1
            go(to: step + 1)
        }
    }

    private func go(to index: Int) {
        step = min(max(index, 0), Self.steps.count)
        if let current {
            controllers.beginLearning(current)
        } else {
            controllers.cancelLearning()
        }
    }

    private static func place(of binding: ControlBinding) -> String {
        switch binding.deck {
        case 0: String(localized: "DECK A · lado izquierdo")
        case 1: String(localized: "DECK B · lado derecho")
        default: String(localized: "CENTRO")
        }
    }

    private static func name(of binding: ControlBinding) -> String {
        let name = ControllerSettingsView.label(binding.function)
        return binding.function == .hotCue ? "\(name) \(Int(binding.parameter) + 1)" : name
    }

    private static func instruction(for binding: ControlBinding) -> String {
        switch binding.function {
        case .jogTouch: return String(localized: "Pon la mano sobre el plato, sin girarlo.")
        case .jogScratch: return String(localized: "Con la mano sobre el plato, gíralo despacio hacia la derecha.")
        case .jogBend: return String(localized: "Gira el plato despacio hacia la derecha empujándolo solo por el borde.")
        case .browse: return String(localized: "Gira despacio hacia la derecha la rueda de buscar canciones.")
        case .hotCue: return String(localized: "Pulsa ese pad, con los pads en modo HOT CUE.")
        default: break
        }
        switch binding.function.kind {
        case .button: return String(localized: "Pulsa el botón.")
        case .absolute: return String(localized: "Mueve el control de un extremo al otro.")
        case .relative: return String(localized: "Gíralo despacio hacia la derecha.")
        }
    }
}
