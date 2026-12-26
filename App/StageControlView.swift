import PhotosUI
import SwiftUI

/// Controls for the show on the television or projector: what kind of event
/// it is, what is on screen, and the special moments of the night.
struct StageControlView: View {
    @Environment(StageController.self) private var stage
    @Environment(GuestController.self) private var guests
    @Environment(ChorusController.self) private var chorus
    @AppStorage("battleFirst") private var battleFirst = "Equipo A"
    @AppStorage("battleSecond") private var battleSecond = "Equipo B"
    @Environment(\.dismiss) private var dismiss
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var isLoadingPhotos = false
    @State private var showsFullScreen = false

    var body: some View {
        @Bindable var stage = stage
        NavigationStack {
            HUDForm {
                Section {
                    StageScreen()
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(Chamfer(cut: 10))
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    Button("Ver a pantalla completa en este iPad", systemImage: "arrow.up.left.and.arrow.down.right") {
                        showsFullScreen = true
                    }
                } header: {
                    Text(stage.isExternalConnected ? String(localized: "Pantalla conectada") : String(localized: "Vista previa"))
                } footer: {
                    Text(stage.isExternalConnected
                        ? String(localized: "Esto es lo que ve el público. Comprueba en Ajustes que el sonido sigue saliendo por donde debe.")
                        : String(localized: "Conecta una tele o un proyector por HDMI, o usa Duplicar pantalla (AirPlay) desde el Centro de control: en lugar de copiar el iPad, mostrará esto."))
                }

                Section {
                    HStack(spacing: 10) {
                        momentButton(String(localized: "Pastel"), "birthday.cake.fill", .cake)
                        momentButton(String(localized: "Brindis"), "wineglass.fill", .toast)
                        momentButton(String(localized: "Cuenta atrás"), "timer", .countdown)
                    }
                    .buttonStyle(.neon)
                    .tint(Neon.amber)
                    if stage.activeMoment != nil {
                        Button("Terminar el momento", role: .cancel) { stage.endMoment() }
                    }
                    Toggle("Con sonido de bocina", isOn: $stage.settings.playsSoundOnMoments)
                } header: {
                    HUDHeader("Momentos")
                }

                Section {
                    NavigationLink {
                        GuestsView()
                    } label: {
                        Label("Invitados: pedir, votar y mensajes", systemImage: "qrcode")
                            .badge(guests.pendingCount)
                    }
                }

                chorusSection

                Section {
                    Picker("Tipo", selection: Binding(
                        get: { stage.settings.template },
                        set: { stage.setTemplate($0) }
                    )) {
                        ForEach(StageController.Template.allCases) { Text($0.label).tag($0) }
                    }
                    TextField("Título", text: $stage.settings.title)
                    TextField("Para quién es (nombres, promoción…)", text: $stage.settings.names)
                } header: {
                    HUDHeader("Evento")
                }

                if stage.settings.template == .newYear {
                    Section {
                        Toggle("Cuenta atrás hasta medianoche", isOn: $stage.settings.countsToMidnight)
                        Toggle("A las 00:00, arrancar el deck que espera", isOn: $stage.settings.playsAtMidnight)
                            .disabled(!stage.settings.countsToMidnight)
                    } header: {
                        HUDHeader("Fin de año")
                    } footer: {
                        Text("La última hora aparece un reloj; los últimos diez segundos, en grande. Deja cargada y sin sonar la canción de medianoche en el otro deck.")
                    }
                }

                Section {
                    Picker("Escena", selection: $stage.settings.scene) {
                        ForEach(StageController.Scene.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if stage.settings.scene == .photos {
                        PhotosPicker(
                            selection: $pickedPhotos, maxSelectionCount: StageController.maximumPhotos,
                            matching: .images
                        ) {
                            Label(
                                stage.photoURLs.isEmpty ? String(localized: "Elegir fotos") : String(localized: "Cambiar fotos (\(stage.photoURLs.count))"),
                                systemImage: "photo.on.rectangle.angled"
                            )
                        }
                        if isLoadingPhotos { ProgressView("Preparando las fotos…") }
                        if let error = stage.photoError { Text(error).foregroundStyle(Neon.red) }
                        if !stage.photoURLs.isEmpty {
                            Button("Quitar las fotos", role: .destructive) { stage.removePhotos() }
                        }
                    }
                    if stage.settings.scene == .camera {
                        Toggle("Cámara frontal", isOn: $stage.settings.usesFrontCamera)
                    }
                    Toggle("Mostrar los videos musicales", isOn: Binding(
                        get: { stage.video.isOn }, set: { stage.video.isOn = $0 }
                    ))
                    Toggle("Efectos al ritmo sobre el video", isOn: Binding(
                        get: { stage.video.addsEffects }, set: { stage.video.addsEffects = $0 }
                    ))
                    .disabled(!stage.video.isOn)
                } header: {
                    HUDHeader("Escena")
                } footer: {
                    Text("Si la canción que suena es un video, su imagen cubre la escena y se mezcla con el crossfader, igual que el sonido. Los textos y la letra siguen encima.")
                }

                Section {
                    LabeledContent("Retraso de la tele") {
                        Text(stage.screenDelay == 0 ? String(localized: "Sin retraso") : String(format: "%.2f s", stage.screenDelay))
                            .monospacedDigit()
                    }
                    Slider(value: $stage.screenDelay, in: 0...StageController.maximumScreenDelay, step: 0.05)
                        .accessibilityLabel("Retraso de la tele")
                } footer: {
                    Text("Por AirPlay la imagen llega tarde. Con música de bombo marcado sonando, sube el ajuste hasta que los destellos de la tele caigan justo con el golpe. Solo afecta a la tele o el proyector; por HDMI suele bastar con dejarlo en cero o muy bajo.")
                }

                Section {
                    Toggle("Título del evento", isOn: $stage.settings.showsTitle)
                    Toggle("Canción que suena y la siguiente", isOn: $stage.settings.showsNowPlaying)
                    Toggle("Cuenta atrás antes de cada subidón", isOn: $stage.settings.showsDropCountdown)
                    Toggle("Confeti en los subidones (cumpleaños)", isOn: $stage.settings.showsConfetti)
                } header: {
                    HUDHeader("En pantalla")
                }
            }
            .navigationTitle("Pantalla del evento")
            .manualHelp("pantalla")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
            .onChange(of: pickedPhotos) { _, items in
                guard !items.isEmpty else { return }
                Task { await importPhotos(items) }
            }
            .fullScreenCover(isPresented: $showsFullScreen) {
                StageScreen()
                    .environment(stage)
                    .onTapGesture { showsFullScreen = false }
                    .overlay(alignment: .topTrailing) {
                        Text("Toca para cerrar")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(12)
                    }
                    .statusBarHidden()
            }
        }
        .preferredColorScheme(.dark)
    }

    /// "El coro es tuyo": the music steps back and the crowd sings.
    @ViewBuilder
    private var chorusSection: some View {
        @Bindable var stage = stage
        @Bindable var chorus = chorus
        Section {
            if chorus.isActive {
                Button("Cancelar el coro", systemImage: "xmark.circle", role: .destructive) { chorus.cancel() }
            } else {
                Button("Coro: cantan todos", systemImage: "music.mic") { chorus.start(duel: false) }
                Button("Duelo de coros", systemImage: "person.2.fill") { chorus.start(duel: true) }
            }
            TextField("Primer bando del duelo", text: $battleFirst)
            TextField("Segundo bando del duelo", text: $battleSecond)
            Toggle("Cortes largos (cuatro compases)", isOn: $chorus.longCuts)
            Toggle("Medir a la sala con el micrófono", isOn: Binding(
                get: { chorus.measuresCrowd },
                set: { on in Task { await chorus.setMeasuresCrowd(on) } }
            ))
            .disabled(chorus.isOpeningMicrophone)
            Toggle("Letra en pantalla durante toda la canción", isOn: $stage.showsLyrics)
            if let record = chorus.record {
                LabeledContent("Récord de la noche", value: "\(record.score) · \(record.title)")
            }
            if let problem = chorus.problem {
                Text(problem).foregroundStyle(Neon.red)
            }
        } header: {
            HUDHeader("El coro es tuyo")
        } footer: {
            Text("Avisa en la pantalla, baja la música un par de compases para que se oiga cantar a la gente y la devuelve de golpe. También está en el botón Coro de la barra. El micrófono mide cuánto cantan: actívalo antes de empezar la fiesta, porque el sonido se corta un instante al abrirlo, y comprueba que la música sigue saliendo por donde debe. Para ver la letra, guarda junto a la canción un archivo .lrc con su mismo nombre.")
        }
    }

    private func momentButton(_ title: String, _ image: String, _ moment: StageController.Moment) -> some View {
        Button {
            stage.trigger(moment)
        } label: {
            Label(title, systemImage: image)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isLoadingPhotos = true
        var pictures: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { pictures.append(data) }
        }
        await stage.setPhotos(pictures)
        pickedPhotos = []
        isLoadingPhotos = false
    }
}
