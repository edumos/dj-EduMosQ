import MusicLibrary
import SwiftUI

/// Plans a night in blocks and has the app propose the music of each one.
struct NightPlanView: View {
    @Environment(NightPlanController.self) private var plan
    @Environment(AutomixController.self) private var automix
    @Environment(\.dismiss) private var dismiss

    private static let levels: [(value: Double, name: String)] = [
        (0.2, String(localized: "Tranquila")), (0.4, String(localized: "Suave")),
        (0.55, String(localized: "Media")), (0.75, String(localized: "Alta")), (0.9, String(localized: "Máxima")),
    ]

    var body: some View {
        @Bindable var plan = plan
        NavigationStack {
            HUDForm {
                ForEach($plan.blocks) { $block in
                    Section {
                        TextField("Nombre del bloque", text: $block.name)
                        Stepper(value: $block.minutes, in: 5...300, step: 5) {
                            LabeledContent("Duración", value: Self.clock(Double(block.minutes) * 60))
                        }
                        Picker("Energía", selection: $block.energy) {
                            ForEach(Self.levels, id: \.value) { Text($0.name).tag($0.value) }
                        }
                        proposal(for: block)
                        Button("Quitar este bloque", systemImage: "trash", role: .destructive) {
                            plan.blocks.removeAll { $0.id == block.id }
                        }
                    }
                }

                Section {
                    Button("Añadir un bloque", systemImage: "plus") { plan.addBlock() }
                    Button("Volver al plan de ejemplo", systemImage: "arrow.uturn.backward") { plan.restoreStandard() }
                } footer: {
                    Text("Total: \(Self.clock(Double(plan.blocks.reduce(0) { $0 + $1.minutes }) * 60))")
                }

                Section {
                    Button("Proponer las canciones", systemImage: "wand.and.stars") { plan.propose() }
                        .disabled(plan.blocks.isEmpty)
                    if !plan.proposal.isEmpty {
                        Button("Guardar cada bloque como playlist", systemImage: "music.note.list") { plan.savePlaylists() }
                        Button("Empezar la noche con Automix", systemImage: "play.fill") {
                            plan.start(fromBlock: 0)
                            dismiss()
                        }
                    }
                    if let note = plan.note {
                        Text(note).foregroundStyle(Neon.amber)
                    }
                } header: {
                    HUDHeader("La música")
                } footer: {
                    Text("La app reparte las canciones analizadas de tu biblioteca: las tranquilas a los bloques tranquilos y las más intensas al baile, sin repetir ninguna y en un orden que mezcla bien. Guarda los bloques como playlists para retocarlos a mano.")
                }
            }
            .navigationTitle("Plan de la noche")
            .navigationBarTitleDisplayMode(.inline)
            .manualHelp("automix")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    /// What was proposed for a block, and the button to start from it.
    @ViewBuilder
    private func proposal(for block: NightBlock) -> some View {
        if let index = plan.blocks.firstIndex(where: { $0.id == block.id }), plan.proposal.indices.contains(index) {
            let tracks = plan.tracks(ofBlock: index)
            DisclosureGroup {
                ForEach(tracks) { track in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                        if let artist = track.artist {
                            Text(artist).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } label: {
                Text("\(String(tracks.count)) canciones · \(Self.clock(plan.lengths.indices.contains(index) ? plan.lengths[index] : 0))")
                    .foregroundStyle(Neon.cyan)
            }
            if !tracks.isEmpty {
                Button("Empezar Automix desde aquí", systemImage: "play") {
                    plan.start(fromBlock: index)
                    dismiss()
                }
            }
        }
    }

    /// 95 → "1 h 35 min"
    private static func clock(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let hours = String(minutes / 60)
        let rest = String(minutes % 60)
        return minutes >= 60 ? String(localized: "\(hours) h \(rest) min") : String(localized: "\(rest) min")
    }
}
