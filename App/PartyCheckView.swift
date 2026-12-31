import AudioEngine
import SwiftUI
import UIKit

/// The check before a party: everything a night depends on, looked at in
/// one place, with what to do about whatever is not ready.
struct PartyCheckView: View {
    @Environment(MixerEngine.self) private var mixer
    @Environment(LibraryModel.self) private var library
    @Environment(ControllerCoordinator.self) private var controllers
    @Environment(StageController.self) private var stage
    @Environment(GuestController.self) private var guests
    @Environment(SafetyController.self) private var safety
    @AppStorage("keepsScreenAwake") private var keepsScreenAwake = true
    /// What the controller had last sent when the screen opened: anything
    /// different means a control was moved during the check.
    @State private var inputAtStart: String?
    @State private var hasNotedInput = false

    enum Status {
        case ready, attention, problem, optional

        var color: Color {
            switch self {
            case .ready: Neon.lime
            case .attention: Neon.amber
            case .problem: Neon.red
            case .optional: Neon.ice.opacity(0.6)
            }
        }

        var icon: String {
            switch self {
            case .ready: "checkmark.circle.fill"
            case .attention: "exclamationmark.triangle.fill"
            case .problem: "xmark.octagon.fill"
            case .optional: "circle.dashed"
            }
        }
    }

    struct Item: Identifiable {
        var id: String
        var status: Status
        var title: String
        var detail: String
    }

    var body: some View {
        let sound = soundItems
        let gear = gearItems
        let show = showItems
        let device = deviceItems
        let everything = sound + gear + show + device
        let problems = everything.filter { $0.status == .problem }.count
        let warnings = everything.filter { $0.status == .attention }.count

        HUDForm {
            Section {
                verdict(problems: problems, warnings: warnings)
            }
            Section {
                ForEach(sound) { row($0) }
                Toggle("Tono de prueba", isOn: Binding(
                    get: { mixer.testToneEnabled },
                    set: { mixer.setTestTone(enabled: $0) }
                ))
            } header: {
                HUDHeader("Sonido")
            } footer: {
                Text("Enciende el tono de prueba y comprueba que suena por los altavoces de la fiesta, no por el iPad ni por la tele.")
            }
            Section {
                ForEach(gear) { row($0) }
            } header: {
                HUDHeader("Controladora y música")
            }
            Section {
                ForEach(show) { row($0) }
            } header: {
                HUDHeader("Pantalla e invitados")
            }
            Section {
                ForEach(device) { row($0) }
            } header: {
                HUDHeader("El iPad")
            } footer: {
                Text("Antes de empezar, activa un modo de concentración (No molestar) en el iPad: una llamada o una alarma paran la música unos segundos.")
            }
        }
        .navigationTitle("Chequeo antes de la fiesta")
        .navigationBarTitleDisplayMode(.inline)
        .manualHelp("seguridad")
        .onAppear {
            inputAtStart = controllers.lastInput
            controllers.isMonitoring = true
        }
        .onDisappear {
            controllers.isMonitoring = false
            if mixer.testToneEnabled { mixer.setTestTone(enabled: false) }
        }
        .onChange(of: controllers.lastInput) {
            if controllers.lastInput != inputAtStart { hasNotedInput = true }
        }
    }

    private func verdict(problems: Int, warnings: Int) -> some View {
        let status: Status = problems > 0 ? .problem : warnings > 0 ? .attention : .ready
        let text: String
        if problems > 0 {
            text = String(localized: "Hay algo que arreglar antes de empezar.")
        } else if warnings > 0 {
            text = String(localized: "Puedes empezar, pero revisa lo que está en amarillo.")
        } else {
            text = String(localized: "Todo listo. ¡A disfrutar!")
        }
        return Label(text, systemImage: status.icon)
            .font(.headline)
            .foregroundStyle(status.color)
            .padding(.vertical, 4)
    }

    private func row(_ item: Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: item.status.icon)
                .foregroundStyle(item.status.color)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.body.weight(.semibold))
                Text(item.detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: - What is checked

    private var hasController: Bool { !controllers.deviceNames.isEmpty }

    private var soundItems: [Item] {
        var items: [Item] = []
        if mixer.isRunning {
            items.append(Item(
                id: "engine", status: .ready, title: String(localized: "Motor de audio en marcha"),
                detail: String(localized: "Latencia de salida: \(String(format: "%.0f ms", mixer.outputLatency * 1_000))")
            ))
        } else {
            items.append(Item(
                id: "engine", status: .problem, title: String(localized: "El motor de audio está parado"),
                detail: mixer.lastError ?? String(localized: "Cierra esta pantalla y toca Iniciar en Motor de audio.")
            ))
        }

        let output = mixer.outputName ?? "—"
        if !mixer.keepsSoundLocal {
            // The music was asked to play in the television.
            if mixer.isOnAirPlay {
                items.append(Item(
                    id: "output", status: .ready, title: String(localized: "El sonido sale por: \(output)"),
                    detail: String(localized: "La música suena en la tele por AirPlay, con cerca de dos segundos de retraso y sin preescucha.")
                ))
            } else {
                items.append(Item(
                    id: "output", status: .problem, title: String(localized: "El sonido no va a la tele"),
                    detail: String(localized: "Abre el engranaje, toca el botón de «Elegir la salida» y elige la tele.")
                ))
            }
        } else if mixer.isOnAirPlay {
            items.append(Item(
                id: "output", status: .problem, title: String(localized: "El sonido se va a la tele"),
                detail: String(localized: "Desconecta el cable de la controladora del iPad y vuelve a conectarlo.")
            ))
        } else if hasController, !mixer.hasHeadphoneOutput {
            items.append(Item(
                id: "output", status: .attention, title: String(localized: "El sonido sale por: \(output)"),
                detail: String(localized: "Hay una controladora conectada, pero el sonido no parece salir por ella. Desconéctala y vuelve a conectarla.")
            ))
        } else {
            items.append(Item(
                id: "output", status: .ready, title: String(localized: "El sonido sale por: \(output)"),
                detail: String(localized: "Compruébalo con el tono de prueba de abajo.")
            ))
        }

        if mixer.hasHeadphoneOutput {
            items.append(Item(
                id: "phones", status: .ready, title: String(localized: "Auriculares con salida propia"),
                detail: String(localized: "La pre-escucha va por los auriculares de la controladora.")
            ))
        } else if mixer.splitCueEnabled {
            items.append(Item(
                id: "phones", status: .ready, title: String(localized: "Auriculares con cable divisor"),
                detail: String(localized: "Split cue está activado: la pre-escucha va por un lado del cable.")
            ))
        } else {
            items.append(Item(
                id: "phones", status: .optional, title: String(localized: "Sin pre-escucha por auriculares"),
                detail: String(localized: "Puedes mezclar igual. Para escuchar antes que el público hace falta una controladora con salida de auriculares o un cable divisor.")
            ))
        }
        return items
    }

    private var gearItems: [Item] {
        var items: [Item] = []
        if !hasController {
            items.append(Item(
                id: "controller", status: .optional, title: String(localized: "Sin controladora"),
                detail: String(localized: "Puedes mezclar en la pantalla. Si tienes una, conéctala y aparecerá aquí.")
            ))
        } else if hasNotedInput {
            items.append(Item(
                id: "controller", status: .ready, title: controllers.deviceNames.joined(separator: ", "),
                detail: String(localized: "Responde: \(controllers.lastInput ?? "")")
            ))
        } else {
            items.append(Item(
                id: "controller", status: .attention, title: controllers.deviceNames.joined(separator: ", "),
                detail: String(localized: "Conectada. Pulsa cualquier botón o mueve un fader para comprobar que responde.")
            ))
        }

        let total = String(library.library.tracks.count)
        let pending = library.pendingAnalysisCount
        if library.library.tracks.isEmpty {
            items.append(Item(
                id: "music", status: .problem, title: String(localized: "No hay música en la biblioteca"),
                detail: String(localized: "Abre Biblioteca y toca + para traer canciones desde Archivos.")
            ))
        } else if pending > 0 {
            items.append(Item(
                id: "music", status: .attention, title: String(localized: "\(total) canciones, \(String(pending)) sin analizar"),
                detail: String(localized: "Deja la app abierta hasta que termine: SYNC, el copiloto y Automix necesitan el análisis.")
            ))
        } else {
            items.append(Item(
                id: "music", status: .ready, title: String(localized: "\(total) canciones analizadas"),
                detail: String(localized: "Tempo, tonalidad y compás listos.")
            ))
        }
        return items
    }

    /// The windows iPadOS has given the app, to tell why a screen is not ours.
    private static var sceneReport: String {
        let roles = UIApplication.shared.openSessions.map { session in
            session.role.rawValue.replacingOccurrences(of: "UIWindowSceneSessionRole", with: "")
        }
        return roles.isEmpty ? "—" : roles.sorted().joined(separator: ", ")
    }

    private var showItems: [Item] {
        var items: [Item] = []
        if stage.isExternalConnected {
            items.append(Item(
                id: "screen", status: .ready, title: String(localized: "Tele o proyector conectado"),
                detail: String(localized: "El espectáculo sale en la pantalla grande y los decks se quedan en el iPad.")
            ))
        } else {
            items.append(Item(
                id: "screen", status: .optional, title: String(localized: "Sin tele ni proyector"),
                detail: String(localized: "Para usarla, conecta un cable HDMI o duplica la pantalla por AirPlay.")
                    + " " + String(localized: "Lo que iPadOS ofrece ahora: \(Self.sceneReport).")
            ))
        }

        if let problem = guests.problem {
            items.append(Item(
                id: "guests", status: .problem, title: String(localized: "La página de invitados no funciona"), detail: problem
            ))
        } else if guests.isRunning, let address = guests.address {
            items.append(Item(
                id: "guests", status: .ready, title: String(localized: "Página de invitados abierta"),
                detail: String(localized: "Pruébala con tu móvil en la misma wifi: \(address)")
            ))
        } else if guests.isRunning {
            items.append(Item(
                id: "guests", status: .attention, title: String(localized: "Página de invitados sin dirección"),
                detail: String(localized: "El iPad no está en ninguna wifi. Conéctalo a la de la fiesta o comparte internet desde un móvil.")
            ))
        } else {
            items.append(Item(
                id: "guests", status: .optional, title: String(localized: "Página de invitados apagada"),
                detail: String(localized: "Se enciende en Pantalla → Invitados.")
            ))
        }
        return items
    }

    private var deviceItems: [Item] {
        var items: [Item] = []
        if let level = safety.batteryLevel {
            let percent = "\(Int((level * 100).rounded())) %"
            if safety.isCharging {
                items.append(Item(
                    id: "battery", status: .ready, title: String(localized: "Batería al \(percent), cargando"),
                    detail: String(localized: "Enchufado: aguanta toda la noche.")
                ))
            } else {
                items.append(Item(
                    id: "battery", status: level < 0.2 ? .problem : .attention,
                    title: String(localized: "Batería al \(percent), sin cargar"),
                    detail: String(localized: "Enchufa el iPad. Con un hub, usa su puerto de carga (PD).")
                ))
            }
        }

        switch safety.thermalState {
        case .serious, .critical:
            items.append(Item(
                id: "heat", status: safety.thermalState == .critical ? .problem : .attention,
                title: String(localized: "El iPad está caliente"),
                detail: String(localized: "Ponlo a la sombra, baja el brillo y sácalo de la funda.")
            ))
        default:
            items.append(Item(
                id: "heat", status: .ready, title: String(localized: "Temperatura normal"),
                detail: String(localized: "Mantén el iPad fuera del sol y lejos de focos.")
            ))
        }

        if let free = SafetyController.freeBytes() {
            let size = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
            items.append(Item(
                id: "disk", status: free < 500_000_000 ? .attention : .ready,
                title: String(localized: "Espacio libre: \(size)"),
                detail: free < 500_000_000
                    ? String(localized: "Poco espacio para grabar la noche entera. Borra algo antes de empezar.")
                    : String(localized: "Suficiente para grabar la mezcla.")
            ))
        }

        items.append(Item(
            id: "awake", status: keepsScreenAwake ? .ready : .attention,
            title: keepsScreenAwake ? String(localized: "La pantalla no se apaga sola") : String(localized: "La pantalla puede apagarse"),
            detail: keepsScreenAwake
                ? String(localized: "«Mantener la pantalla encendida» está activado.")
                : String(localized: "Activa «Mantener la pantalla encendida» en los ajustes.")
        ))

        let rescues = safety.watchesSilence && safety.rescuesAutomatically
        items.append(Item(
            id: "rescue", status: rescues ? .ready : .optional,
            title: rescues ? String(localized: "Rescate automático activado") : String(localized: "Rescate automático apagado"),
            detail: rescues
                ? String(localized: "Si la música se va a acabar, la app hace entrar el otro deck.")
                : String(localized: "Si se te olvida cargar una pista, habrá silencio. Se activa en A prueba de fiesta.")
        ))
        return items
    }
}
