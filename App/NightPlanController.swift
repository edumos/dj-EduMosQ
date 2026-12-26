import Foundation
import MusicLibrary
import Observation

/// The plan of a night: its blocks (reception, dinner, dancing…), and the
/// tracks proposed for each from the library.
@MainActor
@Observable
final class NightPlanController {
    var blocks: [NightBlock] = [] {
        didSet { if blocks != oldValue { save() } }
    }
    /// The tracks of each block, in playing order; empty until proposed.
    private(set) var proposal: [[UUID]] = []
    /// Seconds each block's proposal lasts.
    private(set) var lengths: [TimeInterval] = []
    private(set) var note: String?

    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private weak var automix: AutomixController?

    /// A wedding or a birthday, more or less.
    static var standard: [NightBlock] {
        [
            NightBlock(name: String(localized: "Recepción"), minutes: 45, energy: 0.2),
            NightBlock(name: String(localized: "Cena"), minutes: 60, energy: 0.4),
            NightBlock(name: String(localized: "Baile"), minutes: 120, energy: 0.9),
            NightBlock(name: String(localized: "Cierre"), minutes: 20, energy: 0.55),
        ]
    }

    func attach(library: LibraryModel, automix: AutomixController) {
        self.library = library
        self.automix = automix
        if let data = UserDefaults.standard.data(forKey: planKey),
           let saved = try? JSONDecoder().decode([NightBlock].self, from: data), !saved.isEmpty {
            blocks = saved
        } else {
            blocks = Self.standard
        }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(blocks), forKey: planKey)
        // The proposal was made for other blocks.
        proposal = []
        lengths = []
        note = nil
    }

    func addBlock() {
        blocks.append(NightBlock(name: String(localized: "Bloque nuevo"), minutes: 30, energy: 0.55))
    }

    func restoreStandard() {
        blocks = Self.standard
    }

    func tracks(ofBlock index: Int) -> [Track] {
        guard let library, proposal.indices.contains(index) else { return [] }
        return proposal[index].compactMap { library.library.track($0) }
    }

    /// Chooses the tracks of every block from the analysed tracks whose
    /// files are there.
    func propose() {
        guard let library else { return }
        let candidates = library.library.tracks.filter(\.isAnalysed).map { track in
            NightPlanner.Candidate(
                track: SetCandidate(
                    id: track.id, bpm: track.analysis?.bpm, key: track.analysis?.key, energy: library.energy(of: track)
                ),
                duration: track.duration
            )
        }
        guard !candidates.isEmpty else {
            proposal = []
            lengths = []
            note = String(localized: "No hay canciones analizadas en la biblioteca.")
            return
        }
        proposal = NightPlanner.plan(blocks: blocks, tracks: candidates)
        lengths = proposal.map { NightPlanner.length(of: $0, tracks: candidates) }
        let short = zip(blocks, lengths).contains { Double($0.minutes) * 60 > $1 + 60 }
        note = short ? String(localized: "No hay música suficiente para llenar todos los bloques: añade canciones o acorta alguno.") : nil
    }

    /// Saves each block as a playlist, replacing the ones of an earlier plan
    /// with the same name.
    func savePlaylists() {
        guard let library, !proposal.isEmpty else { return }
        for (index, block) in blocks.enumerated() where proposal.indices.contains(index) {
            let title = block.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = String(localized: "Noche \(String(index + 1)) · \(title)")
            for old in library.library.playlists where old.name == name { library.deletePlaylist(old.id) }
            library.createPlaylist(name: name)
            guard let playlist = library.library.playlists.last(where: { $0.name == name }) else { continue }
            for track in tracks(ofBlock: index) { library.add(track, toPlaylist: playlist.id) }
        }
        note = String(localized: "Guardado: cada bloque es ahora una playlist de la biblioteca.")
    }

    /// Has Automix play the night from block `index` on.
    func start(fromBlock index: Int) {
        guard let automix, proposal.indices.contains(index) else { return }
        let queue = (index..<proposal.count).flatMap { tracks(ofBlock: $0) }
        guard !queue.isEmpty else { return }
        if automix.isRunning { automix.stop() }
        automix.start(with: queue, keepsOrder: true)
    }
}

private let planKey = "nightPlan"
