import Guests
import SwiftUI

/// The DJ's side of what guests do from their phones: turn the page on, run
/// a vote, and deal with requests and messages.
struct GuestsView: View {
    @Environment(GuestController.self) private var guests

    var body: some View {
        Form {
            Section {
                Toggle("Página para los invitados", isOn: Binding(
                    get: { guests.isRunning },
                    set: { $0 ? guests.start() : guests.stop() }
                ))
                if let problem = guests.problem {
                    Text(problem).foregroundStyle(Neon.red)
                }
                if guests.isRunning, let address = guests.address {
                    LabeledContent("Dirección", value: address)
                }
            } footer: {
                Text("Los invitados escanean el código que sale en la pantalla del evento. Tienen que estar "
                    + "en la misma wifi que el iPad. Solo ven títulos y artistas de tu biblioteca; no pueden "
                    + "cambiar nada de la mezcla.")
            }

            if guests.isRunning {
                pollSection
                requestsSection
                messagesSection
            }
        }
        .navigationTitle("Invitados")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var pollSection: some View {
        Section {
            if let poll = guests.board.poll {
                ForEach(Array(poll.options.enumerated()), id: \.offset) { index, option in
                    LabeledContent {
                        Text("\(poll.votes[index])").monospacedDigit()
                    } label: {
                        Text(option.title)
                        Text(option.artist)
                    }
                }
                Button("Cerrar la votación") { guests.closePoll() }
            } else {
                Button("Abrir una votación", systemImage: "chart.bar.fill") { guests.openPoll() }
                if let winner = guests.lastWinner {
                    LabeledContent("Ganó", value: winner.title)
                    Button("Cargarla en el deck libre", systemImage: "arrow.down.circle") { guests.loadWinner() }
                }
            }
        } header: {
            Text("Votación")
        } footer: {
            Text("Propone tres pistas que mezclan bien con la que suena: gane la que gane, la mezcla funciona.")
        }
    }

    @ViewBuilder
    private var requestsSection: some View {
        Section("Peticiones") {
            if guests.board.requests.isEmpty {
                Text("Todavía no han pedido nada.").foregroundStyle(.secondary)
            }
            ForEach(guests.board.requests) { request in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(request.track.title).lineLimit(1)
                        Text(request.track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if request.count > 1 {
                        Text("×\(request.count)").monospacedDigit().foregroundStyle(Neon.amber)
                    }
                    Button("Cargar") { guests.load(request) }
                    Button("Quitar", role: .destructive) { guests.dismiss(request) }
                }
                .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private var messagesSection: some View {
        Section {
            if guests.board.pendingMessages.isEmpty {
                Text("No hay mensajes esperando.").foregroundStyle(.secondary)
            }
            ForEach(guests.board.pendingMessages) { message in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.text)
                        if !message.name.isEmpty {
                            Text(message.name).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Button("Mostrar") { guests.approve(message) }
                    Button("Descartar", role: .destructive) { guests.reject(message) }
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text("Mensajes")
        } footer: {
            Text("Nada sale en pantalla hasta que tú lo apruebes.")
        }
    }
}
