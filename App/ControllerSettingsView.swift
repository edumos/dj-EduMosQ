import Controllers
import SwiftUI

/// MIDI controller settings: what is connected, and which control does what.
/// Tap a function and move a control to assign it.
struct ControllerSettingsView: View {
    @Environment(ControllerCoordinator.self) private var controllers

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
                Button("Restaurar el mapeo de la Hercules Inpulse 300") { controllers.restorePreset() }
            } footer: {
                Text("Para cambiar un control, toca una función de la lista y luego mueve o pulsa el control.")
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
        .navigationTitle("Controlador MIDI")
        .manualHelp("controladora")
        .onAppear { controllers.isMonitoring = true }
        .onDisappear {
            controllers.cancelLearning()
            controllers.isMonitoring = false
        }
    }

    private func row(_ binding: ControlBinding) -> some View {
        let isLearning = controllers.learning == binding
        let control = controllers.mapping.control(for: binding)
        return Button {
            if isLearning { controllers.cancelLearning() } else { controllers.beginLearning(binding) }
        } label: {
            LabeledContent(Self.label(binding.function)) {
                Text(isLearning ? String(localized: "Mueve el control…") : control?.label ?? String(localized: "Sin asignar"))
                    .foregroundStyle(isLearning ? Color.orange : Color.secondary)
            }
        }
        .foregroundStyle(.primary)
        .swipeActions {
            if control != nil {
                Button("Quitar", role: .destructive) { controllers.clear(binding) }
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

    private static func label(_ function: ControlFunction) -> String {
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
