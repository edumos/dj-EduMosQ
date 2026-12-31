import AudioEngine
import AVKit
import SwiftUI

/// Diagnostic sheet: engine state, latency figures and a test tone to check
/// the output chain on a real device.
struct EngineStatusView: View {
    @Environment(MixerEngine.self) private var mixer
    @AppStorage("keepsScreenAwake") private var keepsScreenAwake = true
    @AppStorage("hasSeenTour") private var hasSeenTour = true
    @State private var clipURL: URL?
    @State private var clipProgress: Double?
    @State private var clipError: String?

    /// Makes a vertical video of the recording's most energetic minute.
    @ViewBuilder
    private func clipRows(for recording: URL) -> some View {
        if let clipProgress {
            ProgressView("Creando el vídeo…", value: clipProgress)
        } else {
            Button("Crear vídeo para redes (1 minuto)", systemImage: "film") {
                makeClip(from: recording)
            }
            .disabled(mixer.recorder.isRecording)
        }
        if let clipURL {
            ShareLink("Compartir el vídeo", item: clipURL)
        }
        if let clipError {
            Text(clipError).foregroundStyle(.red)
        }
    }

    private func makeClip(from recording: URL) {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("EduMosQ-clip.mp4")
        var options = ClipExporter.Options(title: recording.deletingPathExtension().lastPathComponent)
        // With photos of the night on the screen's wall, the clip is a memory of it.
        options.photos = AppModel.shared.stage.photoURLs
        clipURL = nil
        clipError = nil
        clipProgress = 0
        Task {
            do {
                try await ClipExporter.export(audio: recording, to: output, options: options) { value in
                    Task { @MainActor in
                        if clipProgress != nil { clipProgress = value }
                    }
                }
                clipURL = output
            } catch {
                clipError = String(localized: "No se pudo crear el vídeo: \(error.localizedDescription)")
            }
            clipProgress = nil
        }
    }

    var body: some View {
        NavigationStack {
            HUDForm {
                Section {
                    NavigationLink {
                        ManualView()
                    } label: {
                        Label("Manual: cómo se usa todo, paso a paso", systemImage: "book.fill")
                    }
                    Button("Repetir el recorrido de bienvenida", systemImage: "sparkles") {
                        hasSeenTour = false
                    }
                } header: {
                    HUDHeader("Ayuda")
                }

                Section {
                    NavigationLink {
                        PartyCheckView()
                    } label: {
                        Label("Chequeo antes de la fiesta", systemImage: "checklist")
                    }
                    SafetySettingsRows()
                } header: {
                    HUDHeader("A prueba de fiesta")
                } footer: {
                    Text("Si la pista que suena se acerca al final y no hay otra sonando, la app avisa 30 segundos antes. Con el rescate automático, a los 10 segundos hace entrar el otro deck; si está vacío, carga una pista que combine o deja la música en bucle.")
                }

                Section {
                    LabeledContent("Estado", value: mixer.isRunning ? String(localized: "En marcha") : String(localized: "Detenido"))
                    LabeledContent("Frecuencia de muestreo", value: "\(Int(mixer.sampleRate)) Hz")
                    LabeledContent("Búfer", value: milliseconds(mixer.bufferDuration))
                    LabeledContent("Latencia de salida", value: milliseconds(mixer.outputLatency))
                    if let error = mixer.lastError {
                        Text(error).foregroundStyle(.red)
                    }
                    Button(mixer.isRunning ? String(localized: "Detener") : String(localized: "Iniciar")) {
                        if mixer.isRunning { mixer.stop() } else { mixer.start() }
                    }
                } header: {
                    HUDHeader("Motor de audio")
                }

                Section {
                    LabeledContent("El sonido sale por", value: mixer.outputName ?? "—")
                    LabeledContent("Salidas en uso", value: String(localized: "\(mixer.outputChannelCount) canales"))
                    LabeledContent("Elegir la salida") {
                        RoutePicker().frame(width: 44, height: 32)
                    }
                    Text(mixer.routeDetail)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Picker("La música suena por", selection: Binding(
                        get: { mixer.keepsSoundLocal },
                        set: { mixer.setKeepsSoundLocal($0) }
                    )) {
                        Text("Altavoces o controladora").tag(true)
                        Text("La tele (AirPlay)").tag(false)
                    }
                    if mixer.keepsSoundLocal {
                        if mixer.isOnAirPlay {
                            Text("El sonido se está yendo a la tele. Desconecta el cable de la controladora del iPad y vuelve a conectarlo: el sistema manda el sonido a lo último que se conecta.")
                                .foregroundStyle(Neon.amber)
                        }
                        Toggle("Forzar el sonido por cable (en pruebas)", isOn: Binding(
                            get: { mixer.forcesWiredOutput },
                            set: { mixer.setForcesWiredOutput($0) }
                        ))
                    } else if mixer.isOnAirPlay {
                        Text("La música suena en la tele y la controladora solo manda. Por AirPlay el sonido llega con cerca de dos segundos de retraso, y no hay preescucha en auriculares.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("El sonido todavía no va a la tele. Toca el botón de «Elegir la salida», aquí arriba, y elige la tele.")
                            .foregroundStyle(Neon.amber)
                    }
                    Toggle("Usar la salida de auriculares de la interfaz", isOn: Binding(
                        get: { mixer.usesHeadphoneOutput },
                        set: { mixer.setUsesHeadphoneOutput($0) }
                    ))
                    Toggle("Split cue (cable divisor)", isOn: Binding(
                        get: { mixer.splitCueEnabled },
                        set: { mixer.setSplitCue($0) }
                    ))
                    Toggle("Voz del copiloto en los auriculares", isOn: Binding(
                        get: { mixer.copilotVoiceEnabled },
                        set: { mixer.setCopilotVoiceEnabled($0) }
                    ))
                    if mixer.copilotVoiceEnabled, !mixer.canSpeakPrivately {
                        Text("La voz solo suena con una salida de auriculares aparte o con split cue: así el público no la oye.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HUDHeader("Auriculares")
                } footer: {
                    Text(mixer.hasHeadphoneOutput
                        ? String(localized: "Máster por las salidas 1-2 y auriculares por las 3-4.")
                        : String(localized: "Sin una interfaz de cuatro salidas, el split cue envía la pre-escucha al canal izquierdo y el máster al derecho, en mono."))
                }

                Section {
                    Toggle("Mantener la pantalla encendida", isOn: $keepsScreenAwake)
                } header: {
                    HUDHeader("Pantalla")
                } footer: {
                    Text("Mientras la app está abierta, el iPad no se apaga ni se bloquea solo. Conviene tenerlo enchufado en sesiones largas.")
                }

                Section {
                    SkinPicker()
                } header: {
                    HUDHeader("Aspecto")
                } footer: {
                    Text("Cambia los colores y la forma de toda la app. Al elegir uno, esta ventana se cierra para que lo veas; la música no se interrumpe.")
                }

                Section {
                    Toggle("Separar batería, bajo y voz al cargar", isOn: Binding(
                        get: { mixer.preparesStems },
                        set: { mixer.setPreparesStems($0) }
                    ))
                    Toggle("Separar con inteligencia artificial", isOn: Binding(
                        get: { mixer.usesStemModel },
                        set: { mixer.setUsesStemModel($0) }
                    ))
                    .disabled(!mixer.preparesStems)
                    NavigationLink("Licencias") { LicensesView() }
                } header: {
                    HUDHeader("Stems")
                } footer: {
                    Text("Con inteligencia artificial las voces salen limpias, pero separar cada pista tarda más y usa más memoria. Sin ella es rápido y la voz es aproximada. El cambio vale para la próxima pista que cargues.")
                }

                Section {
                    NavigationLink("Controlador MIDI") { ControllerSettingsView() }
                } header: {
                    HUDHeader("Controlador")
                }

                Section {
                    NavigationLink("Sesiones grabadas") { SessionsView() }
                    NavigationLink("Copia de seguridad") { BackupView() }
                    if mixer.recorder.isRecording {
                        LabeledContent("Grabando", value: "\(Int(mixer.recorder.elapsed)) s")
                    }
                    if let url = mixer.recorder.lastFileURL {
                        LabeledContent("Última", value: url.lastPathComponent)
                        ShareLink("Compartir la última grabación", item: url)
                        clipRows(for: url)
                    }
                    if let error = mixer.recorder.lastError {
                        Text(error).foregroundStyle(.red)
                    }
                    Text("Las grabaciones se guardan en la carpeta Grabaciones de la app, visible en Archivos.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    HUDHeader("Grabación")
                }

                Section {
                    Toggle("Activar", isOn: Binding(
                        get: { mixer.testToneEnabled },
                        set: { mixer.setTestTone(enabled: $0) }
                    ))
                    LabeledContent("Frecuencia", value: "\(Int(mixer.testToneFrequency)) Hz")
                    Slider(
                        value: Binding(
                            get: { mixer.testToneFrequency },
                            set: { mixer.setTestTone(enabled: mixer.testToneEnabled, frequency: $0) }
                        ),
                        in: 100...2_000
                    )
                } header: {
                    HUDHeader("Tono de prueba")
                }

                Section {
                    LabeledContent("Volumen", value: "\(Int(mixer.masterGain * 100)) %")
                    Slider(
                        value: Binding(get: { mixer.masterGain }, set: { mixer.setMasterGain($0) }),
                        in: 0...1
                    )
                    LevelMeter(label: String(localized: "Máster izquierdo"), peak: mixer.peakLeft, axis: .horizontal)
                        .frame(height: 8)
                    LevelMeter(label: String(localized: "Máster derecho"), peak: mixer.peakRight, axis: .horizontal)
                        .frame(height: 8)
                } header: {
                    HUDHeader("Máster")
                }
            }
            .navigationTitle("EduMosQ")
            .manualHelp("ajustes")
        }
    }

    private func milliseconds(_ seconds: TimeInterval) -> String {
        String(format: "%.1f ms", seconds * 1_000)
    }
}

/// The system's button to choose where the sound goes: the controller, the
/// iPad, a television…
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor(Neon.ice)
        view.activeTintColor = UIColor(Neon.lime)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
