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
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// The deck that asked for a track.
    let target: Deck

    private enum Source: Hashable {
        case all
        case playlist(UUID)
        /// A list that fills itself with whatever meets its filter.
        case smart(UUID)
        /// Tracks that mix well with the deck of this index.
        case compatible(Int)
    }

    @State private var source = Source.all
    @State private var query = ""
    @State private var sort = TrackSort.title
    @State private var isImporting = false
    /// Whether the file browser is open to pick a folder to link, not files.
    @State private var linksFolder = false
    @State private var isNamingPlaylist = false
    @State private var playlistName = ""
    @State private var trackToDelete: Track?
    /// What the chips under the search field ask for.
    @State private var filter = TrackFilter()
    @State private var isNamingSmartList = false
    @State private var smartListName = ""
    @State private var trackToLabel: Track?
    /// Picking several tracks, to put them in a playlist together.
    @State private var isSelecting = false
    @State private var selected: Set<UUID> = []
    /// Whether the playlist being named is for the tracks picked.
    @State private var playlistTakesSelection = false

    var body: some View {
        // Searched once for everything on the screen that shows the result.
        let entries = self.entries
        let playlists = playlistNames
        NavigationStack {
            HUDList {
                if let error = model.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if let status = model.folderStatus {
                    Label(status, systemImage: "folder.badge.gearshape")
                        .font(.footnote)
                        .foregroundStyle(Neon.cyan)
                }
                rows(entries, playlists: playlists)
            }
            .listStyle(.plain)
            .overlay { emptyMessage(entries) }
            .safeAreaInset(edge: .top, spacing: 0) { filterBar(count: entries.count) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isSelecting { selectionBar(entries) }
            }
            .searchable(text: $query, prompt: String(localized: "Título, artista, género, #etiqueta, 120-128…"))
            .navigationTitle(title)
            .manualHelp("biblioteca")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar(entries) }
            .fileImporter(
                isPresented: $isImporting, allowedContentTypes: linksFolder ? [.folder] : [.audio, .movie],
                allowsMultipleSelection: !linksFolder
            ) { result in
                guard case .success(let urls) = result else { return }
                // With a playlist open, what comes in is for that playlist.
                var playlist: UUID?
                if case .playlist(let id) = source { playlist = id }
                if linksFolder {
                    if let folder = urls.first { model.link(folder, into: playlist) }
                } else {
                    model.importFiles(urls, into: playlist)
                }
            }
            .alert("Nueva playlist", isPresented: $isNamingPlaylist) {
                TextField("Nombre", text: $playlistName)
                Button("Crear") {
                    // Opened at once: what is imported next goes into it.
                    let id = model.createPlaylist(name: playlistName)
                    if playlistTakesSelection {
                        model.add(picked, toPlaylist: id)
                        endSelection()
                    }
                    source = .playlist(id)
                    playlistName = ""
                    playlistTakesSelection = false
                }
                Button("Cancelar", role: .cancel) {
                    playlistName = ""
                    playlistTakesSelection = false
                }
            }
            .alert("Nueva lista inteligente", isPresented: $isNamingSmartList) {
                TextField("Nombre", text: $smartListName)
                Button("Guardar") {
                    var saved = filter
                    saved.text = query
                    source = .smart(model.createSmartList(name: smartListName, filter: saved))
                    filter = TrackFilter()
                    query = ""
                    smartListName = ""
                }
                Button("Cancelar", role: .cancel) { smartListName = "" }
            } message: {
                Text("Guarda esta búsqueda y estos filtros. La lista se llena sola con todo lo que los cumpla, también con la música que añadas después.")
            }
            .sheet(item: $trackToLabel) { track in
                TrackLabelEditor(track: track)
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
            .onAppear {
                model.rescan()
                model.checkFolders(automatic: true)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Content

    private var title: String {
        switch source {
        case .all: String(localized: "Biblioteca")
        case .playlist(let id): model.library.playlist(id)?.name ?? String(localized: "Playlist")
        case .smart(let id): model.library.smartList(id)?.name ?? String(localized: "Lista inteligente")
        case .compatible(let index): String(localized: "Compatibles con \(mixer.decks[index].name)")
        }
    }

    private struct Entry: Identifiable {
        let track: Track
        /// Only for suggestions: the tempo change needed to match the deck.
        var tempoChange: Double?
        var id: UUID { track.id }
    }

    /// The playlists each track is in, by name, for the column that says so.
    /// Empty while a playlist is open: every row would say the same.
    private var playlistNames: [UUID: String] {
        if case .playlist = source { return [:] }
        var names: [UUID: [String]] = [:]
        for playlist in model.library.playlists {
            for id in Set(playlist.trackIDs) { names[id, default: []].append(playlist.name) }
        }
        return names.mapValues { $0.joined(separator: ", ") }
    }

    private var entries: [Entry] {
        let library = model.library
        let prepared = model.searchIndex
        switch source {
        case .all:
            let found = library.search(query, sort: sort, filter: filter, index: prepared)
            // Picking several in the library is for filing what has no
            // playlist yet: what already has one stays out of the way.
            guard isSelecting else { return found.map { Entry(track: $0) } }
            let filed = Set(library.playlists.flatMap(\.trackIDs))
            return found.filter { !filed.contains($0.id) }.map { Entry(track: $0) }
        case .smart(let id):
            guard let list = library.smartList(id) else { return [] }
            let listed = library.search(list.filter.text, sort: sort, filter: list.filter, index: prepared)
            return library.search(query, in: listed, sort: nil, filter: filter, index: prepared).map { Entry(track: $0) }
        case .playlist(let id):
            let tracks = library.tracks(inPlaylist: id)
            return library.search(query, in: tracks, sort: nil, filter: filter, index: prepared).map { Entry(track: $0) }
        case .compatible(let index):
            let deck = mixer.decks[index]
            guard let bpm = deck.bpm else { return [] }
            let excluded = Set(model.deckTrackIDs.values)
            let found = library.suggestions(bpm: bpm, key: deck.analysis?.key, excluding: excluded)
            let allowed = Set(
                library.search(query, in: found.map(\.track), sort: nil, filter: filter, index: prepared).map(\.id)
            )
            return found.filter { allowed.contains($0.id) }.map { Entry(track: $0.track, tempoChange: $0.tempoChange) }
        }
    }

    // MARK: - Filters

    private static let tempoBands: [(low: Double?, high: Double?)] = [
        (nil, 99.9), (100, 114.9), (115, 124.9), (125, 134.9), (135, nil),
    ]

    private static func name(low: Double?, high: Double?) -> String {
        func whole(_ value: Double) -> String { String(Int(value.rounded())) }
        switch (low, high) {
        case let (low?, high?): return "\(whole(low))–\(whole(high)) BPM"
        case let (low?, nil): return String(localized: "Desde \(whole(low)) BPM")
        case let (nil, high?): return String(localized: "Hasta \(whole(high)) BPM")
        case (nil, nil): return "BPM"
        }
    }

    private func summary(of chosen: Set<String>, or nothing: String) -> String {
        switch chosen.count {
        case 0: nothing
        case 1: chosen.first ?? nothing
        default: "\(nothing) · \(chosen.count)"
        }
    }

    private func toggle(_ label: String, in set: WritableKeyPath<TrackFilter, Set<String>>) {
        if filter[keyPath: set].contains(label) {
            filter[keyPath: set].remove(label)
        } else {
            filter[keyPath: set].insert(label)
        }
    }

    @ViewBuilder
    private func choice(_ label: String, in set: WritableKeyPath<TrackFilter, Set<String>>) -> some View {
        Button {
            toggle(label, in: set)
        } label: {
            if filter[keyPath: set].contains(label) {
                Label(label, systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
    }

    /// The chips under the search field: tempo, key, genre and tags, all at once.
    private func filterBar(count: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("Cualquier tempo") {
                        filter.minimumBPM = nil
                        filter.maximumBPM = nil
                    }
                    ForEach(Self.tempoBands.indices, id: \.self) { band in
                        let (low, high) = Self.tempoBands[band]
                        Button(Self.name(low: low, high: high)) {
                            filter.minimumBPM = low
                            filter.maximumBPM = high
                        }
                    }
                    ForEach(mixer.decks, id: \.index) { deck in
                        if let bpm = deck.bpm {
                            Button("Cerca del tempo del deck \(deck.name)") {
                                filter.minimumBPM = (bpm * 0.94 * 10).rounded() / 10
                                filter.maximumBPM = (bpm * 1.06 * 10).rounded() / 10
                            }
                        }
                    }
                } label: {
                    let isOn = filter.minimumBPM != nil || filter.maximumBPM != nil
                    Label(Self.name(low: filter.minimumBPM, high: filter.maximumBPM), systemImage: "metronome")
                        .neonChip(isOn: isOn)
                }
                .tint(Neon.cyan)

                Menu {
                    Button("Cualquier tonalidad") { filter.keys = [] }
                    ForEach(mixer.decks, id: \.index) { deck in
                        if let key = deck.analysis?.key {
                            Button("Compatibles con el deck \(deck.name) (\(key.camelot))") {
                                filter.keys = TrackFilter.compatibleKeys(with: key)
                            }
                        }
                    }
                    Menu("Menores (A)") {
                        ForEach(1...12, id: \.self) { number in choice("\(number)A", in: \.keys) }
                    }
                    Menu("Mayores (B)") {
                        ForEach(1...12, id: \.self) { number in choice("\(number)B", in: \.keys) }
                    }
                } label: {
                    Label(summary(of: filter.keys, or: String(localized: "Tonalidad")), systemImage: "music.note")
                        .neonChip(isOn: !filter.keys.isEmpty)
                }
                .tint(Neon.magenta)

                Menu {
                    let genres = model.library.genres
                    if genres.isEmpty {
                        Text("Ninguna pista tiene género todavía. Mantén pulsada una pista para ponérselo.")
                    } else {
                        Button("Cualquier género") { filter.genres = [] }
                        ForEach(genres, id: \.self) { genre in choice(genre, in: \.genres) }
                    }
                } label: {
                    Label(summary(of: filter.genres, or: String(localized: "Género")), systemImage: "guitars")
                        .neonChip(isOn: !filter.genres.isEmpty)
                }
                .tint(Neon.amber)

                Menu {
                    let tags = model.library.tags
                    if tags.isEmpty {
                        Text("Todavía no hay etiquetas. Mantén pulsada una pista para ponerle las tuyas.")
                    } else {
                        Button("Cualquier etiqueta") { filter.tags = [] }
                        ForEach(tags, id: \.self) { tag in choice(tag, in: \.tags) }
                    }
                } label: {
                    Label(summary(of: filter.tags, or: String(localized: "Etiquetas")), systemImage: "tag")
                        .neonChip(isOn: !filter.tags.isEmpty)
                }
                .tint(Neon.lime)

                if !filter.hasNoConditions || !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Guardar como lista", systemImage: "sparkles") { isNamingSmartList = true }
                        .buttonStyle(.neon)
                        .tint(Neon.violet)
                }
                if !filter.hasNoConditions {
                    Button("Quitar filtros", systemImage: "xmark") { filter = TrackFilter() }
                        .buttonStyle(.neon)
                        .tint(Neon.ice)
                }
                Text("\(count) pistas")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Neon.background.opacity(0.9))
    }

    @ViewBuilder
    private func rows(_ entries: [Entry], playlists: [UUID: String]) -> some View {
        if case .playlist(let id) = source, query.isEmpty {
            ForEach(entries) { entry in
                row(entry.track, tempoChange: nil, playlists: nil)
            }
            .onMove { model.moveTracks(inPlaylist: id, fromOffsets: $0, toOffset: $1) }
        } else {
            ForEach(entries) { entry in
                row(entry.track, tempoChange: entry.tempoChange, playlists: playlists[entry.id])
            }
        }
    }

    @ViewBuilder
    private func emptyMessage(_ entries: [Entry]) -> some View {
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
        if !query.isEmpty || !filter.hasNoConditions {
            return String(localized: "Ninguna pista coincide con la búsqueda.")
        }
        if isSelecting, case .all = source, !model.library.tracks.isEmpty {
            return String(localized: "Todas tus canciones están ya en alguna playlist.")
        }
        switch source {
        case .all:
            return String(localized: "La biblioteca está vacía. Importa archivos de audio con el botón +, o cópialos a la carpeta de la app desde Archivos.")
        case .playlist:
            return String(localized: "Esta playlist está vacía. Mantén pulsada una pista de la biblioteca para añadirla.")
        case .smart:
            return String(localized: "Ninguna pista cumple esta lista ahora mismo. Se llenará sola cuando alguna lo haga.")
        case .compatible(let index):
            return mixer.decks[index].bpm == nil
                ? String(localized: "Carga una pista analizada en el deck \(mixer.decks[index].name) para ver sugerencias.")
                : String(localized: "No hay pistas analizadas con tempo y tonalidad compatibles.")
        }
    }

    /// `playlists` names the playlists the track is in. On a wide screen
    /// they get a column of their own; on a phone they go under the title.
    private func row(_ track: Track, tempoChange: Double?, playlists: String?) -> some View {
        let isWide = sizeClass == .regular
        return HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: selected.contains(track.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected.contains(track.id) ? Neon.cyan : Color.secondary)
            }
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
                Text(Self.details(of: track))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !isWide, let playlists {
                    Label(playlists, systemImage: "music.note.list")
                        .font(.caption)
                        .foregroundStyle(Neon.violet)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)

            if isWide {
                Group {
                    if let playlists {
                        Label(playlists, systemImage: "music.note.list")
                            .accessibilityLabel("En las playlists: \(playlists)")
                    } else {
                        Text(verbatim: "")
                    }
                }
                .font(.footnote)
                .foregroundStyle(Neon.violet)
                .lineLimit(1)
                .frame(width: 170, alignment: .leading)
            }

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
        .onTapGesture {
            if isSelecting {
                if selected.contains(track.id) { selected.remove(track.id) } else { selected.insert(track.id) }
            } else {
                load(track, into: target)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelecting && selected.contains(track.id) ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(isSelecting ? Text("Marca o desmarca la pista") : Text("Carga la pista en el deck \(target.name)"))
        .contextMenu { menu(for: track) }
    }

    // MARK: - Picking several

    /// The tracks picked, in the order of the list on the screen.
    @State private var picked: [UUID] = []

    private func endSelection() {
        isSelecting = false
        selected = []
        picked = []
    }

    /// The bar at the bottom while picking: how many, and where to put them.
    private func selectionBar(_ entries: [Entry]) -> some View {
        let ids = entries.map(\.id).filter { selected.contains($0) }
        let open: UUID? = {
            if case .playlist(let id) = source { return id }
            return nil
        }()
        return HStack(spacing: 10) {
            Text("\(ids.count) marcadas")
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button(ids.count == entries.count ? String(localized: "Ninguna") : String(localized: "Todas")) {
                selected = ids.count == entries.count ? [] : Set(entries.map(\.id))
            }
            .tint(Neon.ice)
            Menu {
                ForEach(model.library.playlists.filter { $0.id != open }) { playlist in
                    Button(playlist.name) {
                        model.add(ids, toPlaylist: playlist.id)
                        endSelection()
                    }
                }
                Button("Nueva playlist…", systemImage: "plus") {
                    picked = ids
                    playlistTakesSelection = true
                    isNamingPlaylist = true
                }
            } label: {
                Label("Añadir a playlist", systemImage: "text.badge.plus")
            }
            .tint(Neon.violet)
            .disabled(ids.isEmpty)
            if let open {
                Menu {
                    ForEach(model.library.playlists.filter { $0.id != open }) { playlist in
                        Button(playlist.name) {
                            model.add(ids, toPlaylist: playlist.id, movingFrom: open)
                            endSelection()
                        }
                    }
                    Button("Quitar de esta playlist", systemImage: "minus.circle", role: .destructive) {
                        model.remove(ids, fromPlaylist: open)
                        endSelection()
                    }
                } label: {
                    Label("Mover", systemImage: "arrow.right.circle")
                }
                .tint(Neon.amber)
                .disabled(ids.isEmpty)
            }
            Button("Listo") { endSelection() }
                .tint(Neon.cyan)
        }
        .buttonStyle(.neon)
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Neon.background.opacity(0.95))
    }

    /// Artist, genre and tags on one line.
    private static func details(of track: Track) -> String {
        var parts = [track.artist ?? String(localized: "Artista desconocido")]
        if let genre = track.genre, !genre.isEmpty { parts.append(genre) }
        if !track.tags.isEmpty { parts.append(track.tags.map { "#" + $0 }.joined(separator: " ")) }
        return parts.joined(separator: " · ")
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
        Button("Género y etiquetas…", systemImage: "tag") { trackToLabel = track }
        Button("Eliminar de la biblioteca…", role: .destructive) { trackToDelete = track }
    }

    private func load(_ track: Track, into deck: Deck) {
        Task { await model.load(track, into: deck) }
        dismiss()
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ entries: [Entry]) -> some ToolbarContent {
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
                if !model.library.smartLists.isEmpty {
                    Section {
                        ForEach(model.library.smartLists) { list in
                            Button(list.name, systemImage: "sparkles") { source = .smart(list.id) }
                        }
                    } header: {
                        HUDHeader("Listas inteligentes")
                    }
                }
            } label: {
                Label(title, systemImage: "chevron.down")
                    .labelStyle(.titleAndIcon)
                    .font(.headline)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button(
                isSelecting ? String(localized: "Dejar de seleccionar") : String(localized: "Seleccionar varias"),
                systemImage: "checkmark.circle"
            ) {
                if isSelecting { endSelection() } else { isSelecting = true }
            }
            .disabled(entries.isEmpty && !isSelecting)
            if case .playlist(let id) = source {
                EditButton()
                Button("Eliminar playlist", systemImage: "trash", role: .destructive) {
                    source = .all
                    model.deletePlaylist(id)
                }
            }
            if case .smart(let id) = source {
                Button("Eliminar lista inteligente", systemImage: "trash", role: .destructive) {
                    source = .all
                    model.deleteSmartList(id)
                }
            }
            if isSortable {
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
            Menu {
                Button("Importar archivos…", systemImage: "doc.badge.plus") {
                    linksFolder = false
                    isImporting = true
                }
                Button("Vincular una carpeta…", systemImage: "folder.badge.plus") {
                    linksFolder = true
                    isImporting = true
                }
                if !model.folders.isEmpty {
                    Section {
                        Button("Buscar música nueva", systemImage: "arrow.clockwise") { model.checkFolders() }
                        ForEach(model.folders) { folder in
                            Menu(folder.name) {
                                Button("Desvincular", systemImage: "xmark", role: .destructive) {
                                    model.unlink(folder.id)
                                }
                            }
                        }
                    } header: {
                        HUDHeader("Carpetas vinculadas")
                    }
                }
            } label: {
                Label("Importar", systemImage: "plus")
            }
        }
    }

    private var isSortable: Bool {
        switch source {
        case .all, .smart: true
        case .playlist, .compatible: false
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "--:--" }
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// Sets the genre and the tags of one track.
struct TrackLabelEditor: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let track: Track

    @State private var genre = ""
    @State private var tags: [String] = []
    @State private var newTag = ""

    var body: some View {
        NavigationStack {
            HUDForm {
                Section {
                    TextField("Género", text: $genre)
                    let known = model.library.genres
                    if !known.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(known, id: \.self) { name in
                                    Button(name) { genre = name }
                                        .buttonStyle(.neon)
                                        .tint(Neon.amber)
                                }
                            }
                        }
                    }
                } header: {
                    HUDHeader("Género")
                } footer: {
                    Text("Si el archivo lo trae escrito, la app lo lee sola. Aquí puedes cambiarlo.")
                }

                Section {
                    ForEach(choices, id: \.self) { tag in
                        Toggle("#" + tag, isOn: Binding(
                            get: { has(tag) },
                            set: { isOn in
                                tags.removeAll { same($0, tag) }
                                if isOn { tags.append(tag) }
                            }
                        ))
                    }
                    HStack {
                        TextField("Etiqueta nueva", text: $newTag)
                            .textInputAutocapitalization(.never)
                            .onSubmit(addTag)
                        Button("Añadir", action: addTag)
                            .buttonStyle(.neon)
                            .tint(Neon.lime)
                            .disabled(TrackFilter.cleaned(newTag).isEmpty)
                    }
                } header: {
                    HUDHeader("Etiquetas")
                } footer: {
                    Text("Las etiquetas son tuyas: «boda», «para abrir», «cierre», «pedidas»… Después filtras por ellas o las buscas escribiendo #boda.")
                }
            }
            .navigationTitle(track.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        addTag()
                        model.label(track, genre: genre, tags: tags)
                        dismiss()
                    }
                }
            }
            .onAppear {
                genre = track.genre ?? ""
                tags = track.tags
            }
        }
        .preferredColorScheme(.dark)
    }

    /// The library's tags and the ones just typed here.
    private var choices: [String] {
        var all = model.library.tags
        for tag in tags where !all.contains(where: { same($0, tag) }) { all.append(tag) }
        return all
    }

    private func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    private func has(_ tag: String) -> Bool {
        tags.contains { same($0, tag) }
    }

    private func addTag() {
        let tag = TrackFilter.cleaned(newTag)
        newTag = ""
        guard !tag.isEmpty, !has(tag) else { return }
        tags.append(tag)
    }
}
