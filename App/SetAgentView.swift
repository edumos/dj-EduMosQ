import Analysis
import MusicLibrary
import SwiftUI

/// Ask for a set in your own words: the app reads what you want, chooses the
/// tracks from the library, orders them like a DJ would and can play them.
struct SetAgentView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(AutomixController.self) private var automix
    @Environment(\.dismiss) private var dismiss

    @AppStorage("setAgentText") private var text = ""
    @State private var request: SetRequest?
    @State private var proposal: SetBuilder.Proposal?
    /// Energy of the proposed tracks, 0…1.
    @State private var energies: [UUID: Double] = [:]
    @State private var variation = 0
    @State private var note: String?
    /// The words the proposal on screen was made for.
    @State private var builtText = ""
    @FocusState private var isWriting: Bool

    private static var examples: [String] {
        [
            String(localized: "12 canciones de house entre 122 y 128 bpm, subiendo de energía"),
            String(localized: "Una hora de música tranquila para la cena"),
            String(localized: "20 temas de reggaeton y salsa, 2 minutos cada uno, energía alta"),
        ]
    }

    var body: some View {
        NavigationStack {
            HUDForm {
                Section {
                    TextField("Qué set quieres…", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($isWriting)
                    Button("Armar el set", systemImage: "wand.and.stars") {
                        variation = 0
                        build()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("Escribe o dicta lo que quieres, con tus palabras: cuántas canciones o cuánto tiempo, entre qué BPM, de qué géneros o etiquetas, cómo se mueve la energía y cuánto suena cada canción.")
                }

                if request == nil {
                    Section {
                        ForEach(Self.examples, id: \.self) { example in
                            Button(example) {
                                text = example
                                variation = 0
                                build()
                            }
                        }
                    } header: {
                        HUDHeader("Por ejemplo")
                    }
                }

                if let request {
                    Section {
                        if request.isEmpty {
                            Text("No reconocí ningún criterio. Prueba con una cantidad, un rango de BPM, un género, una etiqueta, la energía o los minutos por canción.")
                                .foregroundStyle(Neon.amber)
                        }
                        ForEach(Self.understood(request), id: \.self) { line in
                            Label(line, systemImage: "checkmark")
                        }
                        ForEach(Self.problems(request), id: \.self) { line in
                            Text(line).foregroundStyle(Neon.amber)
                        }
                    } header: {
                        HUDHeader("Lo que entendí")
                    }
                }

                if let proposal, let request, !request.isEmpty {
                    let tracks = proposal.ids.compactMap { library.library.track($0) }
                    Section {
                        if tracks.isEmpty {
                            Text("Ninguna canción analizada de tu biblioteca cumple lo que pides.")
                                .foregroundStyle(Neon.amber)
                        }
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { position, track in
                            row(track, position: position)
                        }
                        ForEach(notes(proposal), id: \.self) { line in
                            Text(line).foregroundStyle(Neon.amber)
                        }
                    } header: {
                        HUDHeader("El set")
                    } footer: {
                        if !tracks.isEmpty {
                            Text("\(String(tracks.count)) canciones · unos \(String(Int((proposal.seconds / 60).rounded()))) min · elegidas entre \(String(proposal.matching)) que cumplen.")
                        }
                    }

                    if !tracks.isEmpty {
                        Section {
                            Button("Tocarlo con Automix", systemImage: "play.fill") {
                                if automix.isRunning { automix.stop() }
                                automix.start(with: tracks, keepsOrder: true, playLimit: request.secondsPerTrack)
                                dismiss()
                            }
                            Button("Otra propuesta", systemImage: "arrow.triangle.2.circlepath") {
                                variation += 1
                                build()
                            }
                            Button("Guardar como playlist", systemImage: "music.note.list") { save(tracks) }
                            if let note {
                                Text(note).foregroundStyle(Neon.lime)
                            }
                        } footer: {
                            if request.secondsPerTrack != nil {
                                Text("Automix cambiará de canción al cumplirse el tiempo que pediste, con mezclas más cortas. La última canción suena hasta su final.")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Pide un set")
            .navigationBarTitleDisplayMode(.inline)
            .manualHelp("automix")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
            .onChange(of: text) {
                // What is shown was made for other words.
                guard text != builtText else { return }
                request = nil
                proposal = nil
                note = nil
            }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ track: Track, position: Int) -> some View {
        HStack(spacing: 10) {
            Text(String(position + 1))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).lineLimit(1)
                if let artist = track.artist, !artist.isEmpty {
                    Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let energy = energies[track.id] {
                // How intense the track is.
                Capsule().fill(Neon.well)
                    .frame(width: 44, height: 5)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Neon.lime).frame(width: 44 * min(max(energy, 0.05), 1), height: 5)
                    }
            }
            Text(track.analysis?.bpm.map { String(format: "%.0f", $0) } ?? "--")
                .font(.callout.monospacedDigit())
                .frame(width: 36, alignment: .trailing)
            Text(track.analysis?.key?.camelot ?? "--")
                .font(.callout.monospacedDigit())
                .foregroundStyle(Neon.cyan)
                .frame(width: 32, alignment: .trailing)
        }
    }

    // MARK: - Building

    private func build() {
        isWriting = false
        note = nil
        builtText = text
        let all = library.library
        let read = SetRequest.parse(text, genres: all.genres, tags: all.tags)
        request = read
        guard !read.isEmpty else {
            proposal = nil
            return
        }
        func candidate(_ track: Track, energy: Double?) -> SetBuilder.Candidate {
            SetBuilder.Candidate(
                track: SetCandidate(id: track.id, bpm: track.analysis?.bpm, key: track.analysis?.key, energy: energy),
                duration: track.duration, genre: track.genre, tags: track.tags, artist: track.artist,
                isAnalysed: track.isAnalysed
            )
        }
        // The energy is read from each track's saved waveform: only for the
        // tracks that fit, so a big library does not make this slow.
        let fitting = all.tracks.filter { SetBuilder.fits(candidate($0, energy: nil), read) }
        var found: [UUID: Double] = [:]
        for track in fitting {
            if let energy = library.energy(of: track) { found[track.id] = energy }
        }
        let made = SetBuilder.build(read, from: fitting.map { candidate($0, energy: found[$0.id]) }, variation: variation)
        // The bars compare the tracks of this set with each other.
        let shown = made.ids.compactMap { found[$0] }
        if let low = shown.min(), let high = shown.max(), high > low {
            energies = Dictionary(uniqueKeysWithValues: made.ids.compactMap { id in
                found[id].map { (id, ($0 - low) / (high - low)) }
            })
        } else {
            energies = [:]
        }
        proposal = made
    }

    private func save(_ tracks: [Track]) {
        let name = String(localized: "Set · \(String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(28)))")
        for old in library.library.playlists where old.name == name { library.deletePlaylist(old.id) }
        library.createPlaylist(name: name)
        guard let playlist = library.library.playlists.last(where: { $0.name == name }) else { return }
        for track in tracks { library.add(track, toPlaylist: playlist.id) }
        note = String(localized: "Guardado como playlist en la biblioteca.")
    }

    // MARK: - Words

    private static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static func clock(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// What was read in the request, a line for each thing.
    private static func understood(_ request: SetRequest) -> [String] {
        var lines: [String] = []
        if let count = request.count {
            lines.append(String(localized: "\(String(count)) canciones"))
        }
        if let minutes = request.totalMinutes {
            lines.append(String(localized: "Unos \(number(minutes)) min en total"))
        }
        switch (request.minimumBPM, request.maximumBPM) {
        case (let low?, let high?): lines.append(String(localized: "Entre \(number(low)) y \(number(high)) BPM"))
        case (let low?, nil): lines.append(String(localized: "Desde \(number(low)) BPM"))
        case (nil, let high?): lines.append(String(localized: "Hasta \(number(high)) BPM"))
        case (nil, nil): break
        }
        if !request.genres.isEmpty {
            lines.append(String(localized: "Género: \(request.genres.joined(separator: ", "))"))
        }
        if !request.excludedGenres.isEmpty {
            lines.append(String(localized: "Sin: \(request.excludedGenres.joined(separator: ", "))"))
        }
        if !request.tags.isEmpty {
            lines.append(String(localized: "Etiquetas: \(request.tags.joined(separator: ", "))"))
        }
        switch request.shape {
        case .rising: lines.append(String(localized: "La energía va subiendo"))
        case .falling: lines.append(String(localized: "La energía va bajando"))
        case .steady: lines.append(String(localized: "La energía se mantiene"))
        case .arc: lines.append(String(localized: "La energía sube hasta un punto alto"))
        case nil: break
        }
        if let level = request.level {
            lines.append(level > 0.5 ? String(localized: "Intensidad alta") : String(localized: "Intensidad baja"))
        }
        if let seconds = request.secondsPerTrack {
            lines.append(String(localized: "Como mucho \(clock(seconds)) cada canción"))
        }
        return lines
    }

    /// What was asked for and the library cannot give.
    private static func problems(_ request: SetRequest) -> [String] {
        var lines: [String] = []
        if !request.missingGenres.isEmpty {
            let names = request.missingGenres.joined(separator: ", ")
            lines.append(String(localized: "Ninguna canción de tu biblioteca tiene como género: \(names). Puedes ponérselo manteniendo pulsada la canción en la biblioteca."))
        }
        if !request.missingTags.isEmpty {
            let names = request.missingTags.map { "#" + $0 }.joined(separator: ", ")
            lines.append(String(localized: "No tienes esta etiqueta en la biblioteca: \(names)."))
        }
        return lines
    }

    private func notes(_ proposal: SetBuilder.Proposal) -> [String] {
        proposal.notes.compactMap { note -> String? in
            switch note {
            case .fewer(let found, let wanted):
                return found == 0 ? nil : String(localized: "Solo \(String(found)) canciones cumplen lo que pides; hacían falta \(String(wanted)).")
            case .notAnalysed(let count):
                return String(localized: "\(String(count)) canciones que cumplen quedaron fuera porque aún no están analizadas.")
            case .tempoJump(let from, let to):
                guard let first = library.library.track(from), let second = library.library.track(to) else { return nil }
                return String(localized: "Entre «\(first.title)» y «\(second.title)» el tempo salta demasiado para mezclar al compás: ahí habrá un fundido.")
            }
        }
    }
}
