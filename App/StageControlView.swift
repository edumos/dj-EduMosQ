import PhotosUI
import SwiftUI

/// Controls for the show on the television or projector: what kind of event
/// it is, what is on screen, and the special moments of the night.
struct StageControlView: View {
    @Environment(StageController.self) private var stage
    @Environment(GuestController.self) private var guests
    @Environment(\.dismiss) private var dismiss
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var isLoadingPhotos = false
    @State private var showsFullScreen = false

    var body: some View {
        @Bindable var stage = stage
        NavigationStack {
            Form {
                Section {
                    StageScreen()
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(Chamfer(cut: 10))
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    Button("Ver a pantalla completa en este iPad", systemImage: "arrow.up.left.and.arrow.down.right") {
                        showsFullScreen = true
                    }
                } header: {
                    Text(stage.isExternalConnected ? "Pantalla conectada" : "Vista previa")
                } footer: {
                    Text(stage.isExternalConnected
                        ? "Esto es lo que ve el público. Comprueba en Ajustes que el sonido sigue saliendo por donde debe."
                        : "Conecta una tele o un proyector por HDMI, o usa Duplicar pantalla (AirPlay) "
                            + "desde el Centro de control: en lugar de copiar el iPad, mostrará esto.")
                }

                Section("Momentos") {
                    HStack(spacing: 10) {
                        momentButton("Pastel", "birthday.cake.fill", .cake)
                        momentButton("Brindis", "wineglass.fill", .toast)
                        momentButton("Cuenta atrás", "timer", .countdown)
                    }
                    .buttonStyle(.neon)
                    .tint(Neon.amber)
                    if stage.activeMoment != nil {
                        Button("Terminar el momento", role: .cancel) { stage.endMoment() }
                    }
                    Toggle("Con sonido de bocina", isOn: $stage.settings.playsSoundOnMoments)
                }

                Section {
                    NavigationLink {
                        GuestsView()
                    } label: {
                        Label("Invitados: pedir, votar y mensajes", systemImage: "qrcode")
                            .badge(guests.pendingCount)
                    }
                }

                Section("Evento") {
                    Picker("Tipo", selection: Binding(
                        get: { stage.settings.template },
                        set: { stage.setTemplate($0) }
                    )) {
                        ForEach(StageController.Template.allCases) { Text($0.label).tag($0) }
                    }
                    TextField("Título", text: $stage.settings.title)
                    TextField("Para quién es (nombres, promoción…)", text: $stage.settings.names)
                }

                if stage.settings.template == .newYear {
                    Section {
                        Toggle("Cuenta atrás hasta medianoche", isOn: $stage.settings.countsToMidnight)
                        Toggle("A las 00:00, arrancar el deck que espera", isOn: $stage.settings.playsAtMidnight)
                            .disabled(!stage.settings.countsToMidnight)
                    } header: {
                        Text("Fin de año")
                    } footer: {
                        Text("La última hora aparece un reloj; los últimos diez segundos, en grande. "
                            + "Deja cargada y sin sonar la canción de medianoche en el otro deck.")
                    }
                }

                Section("Escena") {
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
                                stage.photoURLs.isEmpty ? "Elegir fotos" : "Cambiar fotos (\(stage.photoURLs.count))",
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
                }

                Section {
                    LabeledContent("Retraso de la tele") {
                        Text(stage.screenDelay == 0 ? "Sin retraso" : String(format: "%.2f s", stage.screenDelay))
                            .monospacedDigit()
                    }
                    Slider(value: $stage.screenDelay, in: 0...StageController.maximumScreenDelay, step: 0.05)
                        .accessibilityLabel("Retraso de la tele")
                } footer: {
                    Text("Por AirPlay la imagen llega tarde. Con música de bombo marcado sonando, sube el "
                        + "ajuste hasta que los destellos de la tele caigan justo con el golpe. Solo afecta a "
                        + "la tele o el proyector; por HDMI suele bastar con dejarlo en cero o muy bajo.")
                }

                Section("En pantalla") {
                    Toggle("Título del evento", isOn: $stage.settings.showsTitle)
                    Toggle("Canción que suena y la siguiente", isOn: $stage.settings.showsNowPlaying)
                    Toggle("Cuenta atrás antes de cada subidón", isOn: $stage.settings.showsDropCountdown)
                    Toggle("Confeti en los subidones (cumpleaños)", isOn: $stage.settings.showsConfetti)
                }
            }
            .navigationTitle("Pantalla del evento")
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
