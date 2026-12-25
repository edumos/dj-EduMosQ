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
                Text(controllers.lastInput ?? "Pulsa o mueve un control.")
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
                Text(isLearning ? "Mueve el control…" : control?.label ?? "Sin asignar")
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
        case .play: "Reproducir / pausa"
        case .cue: "Cue"
        case .sync: "Sync"
        case .headphoneCue: "Pre-escucha en auriculares"
        case .load: "Cargar la pista seleccionada"
        case .slip: "Slip"
        case .quantize: "Cuantizar"
        case .keyLock: "Key lock"
        case .loopIn: "Loop in"
        case .loopOut: "Loop out"
        case .loopToggle: "Loop automático"
        case .loopHalve: "Loop a la mitad"
        case .loopDouble: "Loop al doble"
        case .beatJumpBack: "Salto atrás"
        case .beatJumpForward: "Salto adelante"
        case .effectToggle: "Efecto sí / no"
        case .jogTouch: "Plato: tocar"
        case .hotCue: "Hot cue"
        case .clearHotCue: "Borrar hot cue"
        case .loopRoll: "Loop roll"
        case .volume: "Volumen"
        case .trim: "Ganancia"
        case .eqLow: "EQ graves"
        case .eqMid: "EQ medios"
        case .eqHigh: "EQ agudos"
        case .filter: "Filtro"
        case .tempo: "Tempo"
        case .effectAmount: "Cantidad de efecto"
        case .jogScratch: "Plato: girar (scratch)"
        case .jogBend: "Plato: borde (empujar)"
        case .crossfader: "Crossfader"
        case .masterVolume: "Volumen máster"
        case .phonesVolume: "Volumen de auriculares"
        case .cueMix: "Mezcla cue / máster"
        case .browse: "Explorar la biblioteca"
        case .samplerPad: "Pad del sampler"
        case .samplerStop: "Parar pad del sampler"
        case .record: "Grabar"
        }
    }
}
