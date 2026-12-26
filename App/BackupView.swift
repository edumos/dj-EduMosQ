import MusicLibrary
import SwiftUI
import UniformTypeIdentifiers

/// Makes a backup of everything but the music, and brings one back.
struct BackupView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(SessionController.self) private var sessions
    @State private var fileURL: URL?
    @State private var isImporting = false
    @State private var found: Backup?
    @State private var message: String?
    @State private var failure: String?

    /// The settings that travel in a backup. Nothing else is read from a file.
    static let settingKeys = [
        "automixLikeDJ", "automixLikeMe", "automixPlansOrder", "battleFirst", "battleSecond", "chorusLongCuts",
        "coachBestScores", "controllerMapping", "copilotVoice", "graphicEQ", "graphicEQEnabled",
        "keepsScreenAwake", "keepsSoundLocal", "nightPlan", "performanceMode", "preparesStems", "safetyRescues",
        "safetyWatchesSilence", "stageScreenDelay", "stageSettings", "stageShowsLyrics",
        "transitionPhraseBeats", "usesHeadphoneOutput",
    ]

    var body: some View {
        HUDForm {
            Section {
                LabeledContent("Canciones", value: "\(library.library.tracks.count)")
                LabeledContent("Playlists", value: "\(library.library.playlists.count)")
                LabeledContent("Sesiones grabadas", value: "\(sessions.sessions.count)")
                Button("Crear copia de seguridad", systemImage: "square.and.arrow.down.on.square") { create() }
                if let fileURL {
                    ShareLink(item: fileURL) {
                        Label("Guardar o enviar la copia", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                HUDHeader("Guardar")
            } footer: {
                Text("La copia lleva la biblioteca con sus playlists, cues y análisis, las sesiones grabadas y los ajustes. Guárdala en Archivos, en iCloud Drive o envíatela. La música no va dentro: guarda aparte los archivos de audio de la carpeta de la app.")
            }

            Section {
                Button("Recuperar una copia…", systemImage: "arrow.counterclockwise") { isImporting = true }
                if let message {
                    Text(message).foregroundStyle(Neon.lime)
                }
                if let failure {
                    Text(failure).foregroundStyle(Neon.red)
                }
            } header: {
                HUDHeader("Recuperar")
            } footer: {
                Text("En un iPad nuevo: copia primero tu música a la carpeta de la app en Archivos y luego recupera la copia. Las canciones se reconocen por el nombre del archivo.")
            }
        }
        .navigationTitle("Copia de seguridad")
        .navigationBarTitleDisplayMode(.inline)
        .manualHelp("ajustes")
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { read(url) }
        }
        .confirmationDialog(
            "¿Recuperar esta copia?", isPresented: Binding(get: { found != nil }, set: { if !$0 { found = nil } }),
            titleVisibility: .visible
        ) {
            Button("Recuperar y sustituir lo actual", role: .destructive) { restore() }
            Button("Cancelar", role: .cancel) { found = nil }
        } message: {
            Text(summary)
        }
    }

    private var summary: String {
        guard let found else { return "" }
        let date = found.created.formatted(date: .abbreviated, time: .shortened)
        let tracks = String(found.library.tracks.count)
        let playlists = String(found.library.playlists.count)
        let recorded = String(found.sessions.count)
        return String(localized: "Copia del \(date): \(tracks) canciones, \(playlists) playlists y \(recorded) sesiones. Sustituye la biblioteca y los ajustes que hay ahora en este iPad.")
    }

    private func create() {
        message = nil
        failure = nil
        let backup = Backup(
            created: Date(),
            app: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            library: library.library, sessions: sessions.sessions,
            settings: Backup.settings(from: .standard, keys: Self.settingKeys)
        )
        let day = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("EduMosQ copia \(day).json")
        do {
            try backup.encoded().write(to: url, options: .atomic)
            fileURL = url
        } catch {
            failure = String(localized: "No se pudo crear la copia: \(error.localizedDescription)")
        }
    }

    private func read(_ url: URL) {
        message = nil
        failure = nil
        // Files picked through the document browser need this to be readable.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            found = try Backup.decode(Data(contentsOf: url))
        } catch Backup.ReadError.tooNew {
            failure = String(localized: "Esa copia se hizo con una versión más nueva de la app. Actualiza la app y vuelve a intentarlo.")
        } catch {
            failure = String(localized: "Ese archivo no es una copia de seguridad de esta app.")
        }
    }

    private func restore() {
        guard let backup = found else { return }
        found = nil
        library.restore(backup.library)
        sessions.restore(backup.sessions)
        backup.restoreSettings(to: .standard, keys: Self.settingKeys)
        message = String(localized: "Copia recuperada. Cierra la app del todo y vuelve a abrirla para que los ajustes se apliquen.")
    }
}
