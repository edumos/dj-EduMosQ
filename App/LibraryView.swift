import Analysis
import AudioEngine
import MusicLibrary
import SwiftUI
import UniformTypeIdentifiers

/// The music library: all tracks, playlists, or what would mix well with a
/// deck. Opened from a deck's load button; tapping a track loads it there.
struct LibraryView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(MixerEngine.self) private var mixer
    @Environment(AutomixController.self) private var automix
    @Environment(\.dismiss) private var dismiss

    /// The deck that asked for a track.
    let target: Deck

    private enum Source: Hashable {
        case all
        case playlist(UUID)
        /// Tracks that mix well with the deck of this index.
        case compatible(Int)
    }

    @State private var source = Source.all
    @State private var query = ""
    @State private var sort = TrackSort.title
    @State private var isImporting = false
    @State private var isNamingPlaylist = false
    @State private var playlistName = ""
    @State private var trackToDelete: Track?

    var body: some View {
        NavigationStack {
            HUDList {
                if let error = model.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                rows
            }
            .listStyle(.plain)
            .overlay { emptyMessage }
            .searchable(text: $query, prompt: String(localized: "Título, artista, BPM o tonalidad"))
            .navigationTitle(title)
            .manualHelp("biblioteca")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.audio, .movie], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.importFiles(urls) }
            }
            .alert("Nueva playlist", isPresented: $isNamingPlaylist) {
                TextField("Nombre", text: $playlistName)
                Button("Crear") {
                    model.createPlaylist(name: playlistName)
                    playlistName = ""
                }
                Button("Cancelar", role: .cancel) { playlistName = "" }
            }
            .confirmationDialog(
                "¿Eliminar «\(trackToDelete?.title ?? "")»?",
                isPresented: Binding(get: { trackToDelete != nil }, set: { if !$0 { trackToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Eliminar pista y archivo", role: .destructive) {
                    if let track = trackToDelete { model.delete(track) }
                    trackToDelete = nil
                }
                Button("Cancelar", role: .cancel) { trackToDelete = nil }
            } message: {
                Text("Se borra de la biblioteca y de todas las playlists, junto con su archivo dentro de la app. No se puede deshacer.")
            }
            .onAppear { model.rescan() }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Content

    private var title: String {
        switch source {
        case .all: String(localized: "Biblioteca")
        case .playlist(let id): model.library.playlist(id)?.name ?? String(localized: "Playlist")
        case .compatible(let index): String(localized: "Compatibles con \(mixer.decks[index].name)")
        }
    }

    private struct Entry: Identifiable {
        let track: Track
        /// Only for suggestions: the tempo change needed to match the deck.
        var tempoChange: Double?
        var id: UUID { track.id }
    }

    private var entries: [Entry] {
        switch source {
        case .all:
            return model.library.search(query, sort: sort).map { Entry(track: $0) }
        case .playlist(let id):
            let tracks = model.library.tracks(inPlaylist: id)
            return model.library.search(query, in: tracks, sort: nil).map { Entry(track: $0) }
        case .compatible(let index):
            let deck = mixer.decks[index]
            guard let bpm = deck.bpm else { return [] }
            let excluded = Set(model.deckTrackIDs.values)
            let found = model.library.suggestions(bpm: bpm, key: deck.analysis?.key, excluding: excluded)
            let allowed = Set(model.library.search(query, in: found.map(\.track), sort: nil).map(\.id))
            return found.filter { allowed.contains($0.id) }.map { Entry(track: $0.track, tempoChange: $0.tempoChange) }
        }
    }

    @ViewBuilder
    private var rows: some View {
        let entries = self.entries
        if case .playlist(let id) = source, query.isEmpty {
            ForEach(entries) { entry in
                row(entry.track, tempoChange: nil)
            }
            .onMove { model.moveTracks(inPlaylist: id, fromOffsets: $0, toOffset: $1) }
        } else {
            ForEach(entries) { entry in
                row(entry.track, tempoChange: entry.tempoChange)
            }
        }
    }

    @ViewBuilder
    private var emptyMessage: some View {
        if entries.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "music.note.list").font(.largeTitle)
                Text(emptyText).multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
            .padding(32)
        }
    }

    private var emptyText: String {
        if !query.isEmpty { return String(localized: "Ninguna pista coincide con la búsqueda.") }
        switch source {
        case .all:
            return String(localized: "La biblioteca está vacía. Importa archivos de audio con el botón +, o cópialos a la carpeta de la app desde Archivos.")
        case .playlist:
            return String(localized: "Esta playlist está vacía. Mantén pulsada una pista de la biblioteca para añadirla.")
        case .compatible(let index):
            return mixer.decks[index].bpm == nil
                ? String(localized: "Carga una pista analizada en el deck \(mixer.decks[index].name) para ver sugerencias.")
                : String(localized: "No hay pistas analizadas con tempo y tonalidad compatibles.")
        }
    }

    private func row(_ track: Track, tempoChange: Double?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(track.title).font(.body.weight(.medium)).lineLimit(1)
                    if track.mayHaveVideo {
                        Image(systemName: "film")
                            .font(.caption)
                            .foregroundStyle(Neon.cyan)
                            .accessibilityLabel("Video musical")
                    }
                }
                Text(track.artist ?? String(localized: "Artista desconocido"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)

            if let tempoChange {
                Text(String(format: "%+.1f %%", tempoChange * 100))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .trailing)
            }
            if track.isAnalysed {
                Text(track.analysis?.bpm.map { String(format: "%.1f", $0) } ?? "--")
                    .frame(width: 56, alignment: .trailing)
                Text(track.analysis?.key?.camelot ?? "--")
                    .frame(width: 36, alignment: .trailing)
            } else if model.analysingTrackID == track.id {
                ProgressView().frame(width: 100, alignment: .trailing)
            } else {
                Text("Sin analizar").foregroundStyle(.secondary).frame(width: 100, alignment: .trailing)
            }
            Text(Self.clock(track.duration))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
        .font(.system(.footnote, design: .monospaced))
        .contentShape(Rectangle())
        .onTapGesture { load(track, into: target) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Carga la pista en el deck \(target.name)")
        .contextMenu { menu(for: track) }
    }

    @ViewBuilder
    private func menu(for track: Track) -> some View {
        ForEach(mixer.decks, id: \.index) { deck in
            Button("Cargar en el deck \(deck.name)") { load(track, into: deck) }
        }
        if !model.library.playlists.isEmpty {
            Menu("Añadir a playlist") {
                ForEach(model.library.playlists) { playlist in
                    Button(playlist.name) { model.add(track, toPlaylist: playlist.id) }
                }
            }
        }
        if case .playlist(let id) = source {
            Button("Quitar de esta playlist") { model.remove(track, fromPlaylist: id) }
        }
        Button("Eliminar de la biblioteca…", role: .destructive) { trackToDelete = track }
    }

    private func load(_ track: Track, into deck: Deck) {
        Task { await model.load(track, into: deck) }
        dismiss()
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cerrar") { dismiss() }
        }
        ToolbarItem(placement: .principal) {
            Menu {
                Button("Biblioteca") { source = .all }
                ForEach(mixer.decks, id: \.index) { deck in
                    Button("Compatibles con \(deck.name)") { source = .compatible(deck.index) }
                }
                Section {
                    ForEach(model.library.playlists) { playlist in
                        Button(playlist.name) { source = .playlist(playlist.id) }
                    }
                    Button("Nueva playlist…") { isNamingPlaylist = true }
                } header: {
                    HUDHeader("Playlists")
                }
            } label: {
                Label(title, systemImage: "chevron.down")
                    .labelStyle(.titleAndIcon)
                    .font(.headline)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if case .playlist(let id) = source {
                EditButton()
                Button("Eliminar playlist", systemImage: "trash", role: .destructive) {
                    source = .all
                    model.deletePlaylist(id)
                }
            }
            if source == .all {
                Menu {
                    Picker("Ordenar", selection: $sort) {
                        Text("Título").tag(TrackSort.title)
                        Text("Artista").tag(TrackSort.artist)
                        Text("BPM").tag(TrackSort.bpm)
                        Text("Tonalidad").tag(TrackSort.key)
                        Text("Añadidas recientemente").tag(TrackSort.dateAdded)
                    }
                } label: {
                    Label("Ordenar", systemImage: "arrow.up.arrow.down")
                }
            }
            Button("Automix", systemImage: "wand.and.stars") {
                automix.start(with: entries.map(\.track))
                dismiss()
            }
            .disabled(entries.isEmpty)
            Button("Importar", systemImage: "plus") { isImporting = true }
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "--:--" }
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
