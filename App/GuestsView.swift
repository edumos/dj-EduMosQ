import Guests
import SwiftUI

/// The DJ's side of what guests do from their phones: turn the page on, run
/// a vote, and deal with requests and messages.
struct GuestsView: View {
    @Environment(GuestController.self) private var guests
    @AppStorage("battleFirst") private var battleFirst = "Equipo A"
    @AppStorage("battleSecond") private var battleSecond = "Equipo B"

    var body: some View {
        HUDForm {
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
                Text("Los invitados escanean el código que sale en la pantalla del evento. Tienen que estar en la misma wifi que el iPad. Solo ven títulos y artistas de tu biblioteca; no pueden cambiar nada de la mezcla.")
            }

            if guests.isRunning {
                requestsSection
                messagesSection
                photosSection
                pollSection
                gamesSection
                lightsSection
                memorySection
            }
        }
        .navigationTitle("Invitados")
        .manualHelp("invitados")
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
                Button(poll.isBattle ? String(localized: "Cerrar y anunciar quién gana") : String(localized: "Cerrar la votación")) { guests.closePoll() }
            } else {
                Button("Abrir una votación", systemImage: "chart.bar.fill") { guests.openPoll() }
                if let winner = guests.lastWinner {
                    LabeledContent("Ganó", value: winner.title)
                    Button("Cargarla en el deck libre", systemImage: "arrow.down.circle") { guests.loadWinner() }
                } else if let title = guests.announcedWinner {
                    LabeledContent("Ganó y está cargada", value: title)
                }
            }
            Toggle("Cargar sola la ganadora", isOn: Binding(
                get: { guests.loadsWinner }, set: { guests.loadsWinner = $0 }
            ))
        } header: {
            HUDHeader("Votación")
        } footer: {
            Text("Propone tres pistas que mezclan bien con la que suena: gane la que gane, la mezcla funciona.")
        }
    }

    @ViewBuilder
    private var requestsSection: some View {
        Section {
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
        } header: {
            HUDHeader("Peticiones")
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
            HUDHeader("Mensajes")
        } footer: {
            Text("Nada sale en pantalla hasta que tú lo apruebes.")
        }
    }

    @ViewBuilder
    private var photosSection: some View {
        Section {
            if guests.board.pendingPhotos.isEmpty {
                Text("No hay fotos esperando.").foregroundStyle(.secondary)
            }
            ForEach(guests.board.pendingPhotos) { photo in
                HStack(spacing: 10) {
                    if let image = UIImage(data: photo.data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 96, height: 72)
                            .clipped()
                    }
                    Text(photo.name.isEmpty ? String(localized: "Sin nombre") : photo.name)
                        .foregroundStyle(photo.name.isEmpty ? .secondary : .primary)
                    Spacer(minLength: 0)
                    Button("Mostrar") { guests.approve(photo) }
                    Button("Descartar", role: .destructive) { guests.reject(photo) }
                }
                .buttonStyle(.borderless)
            }
        } header: {
            HUDHeader("Fotos de los invitados")
        } footer: {
            Text("Al aprobarla sale unos segundos en la pantalla y se queda en el muro de fotos.")
        }
    }

    @ViewBuilder
    private var gamesSection: some View {
        Section {
            if guests.board.quiz != nil {
                LabeledContent("Respuestas", value: "\(guests.board.quiz?.answers.count ?? 0)")
                Button("Terminar la ronda", role: .destructive) { guests.endQuiz() }
            } else {
                Button("Adivina la canción: empezar ronda", systemImage: "questionmark.circle.fill") {
                    guests.startQuiz()
                }
            }
            ForEach(Array(guests.board.scoreboard.prefix(5).enumerated()), id: \.offset) { place, score in
                LabeledContent("\(place + 1). \(score.name)", value: "\(score.points)")
            }
            if !guests.board.scoreboard.isEmpty {
                Button("Poner el marcador a cero", role: .destructive) { guests.resetScores() }
            }
            if let problem = guests.gameProblem {
                Text(problem).foregroundStyle(Neon.red)
            }
        } header: {
            HUDHeader("Adivina la canción")
        } footer: {
            Text("Empiézala justo al entrar una pista nueva. Durante 20 segundos la pantalla oculta el título y los invitados eligen entre cuatro desde el móvil; quien acierta antes gana más puntos.")
        }

        Section {
            TextField("Primer bando", text: $battleFirst)
            TextField("Segundo bando", text: $battleSecond)
            Button("Abrir la votación de la batalla", systemImage: "figure.dance") {
                guests.openBattle(battleFirst, battleSecond)
            }
            .disabled(guests.board.poll != nil)
        } header: {
            HUDHeader("Batalla de baile")
        } footer: {
            Text("Los invitados votan desde el móvil y las barras se mueven en la pantalla. Se cierra arriba, en Votación.")
        }
    }

    @ViewBuilder
    private var lightsSection: some View {
        Section {
            Toggle("Mar de luces", isOn: Binding(get: { guests.lightsOn }, set: { guests.setLights($0) }))
        } footer: {
            Text("Los invitados que lo activen en su página verán su móvil encenderse de colores al ritmo de la pista que suena, con un estallido blanco en los subidones. Son cambios suaves, sin destellos rápidos; aun así, avisa antes de usarlo.")
        }
    }

    @ViewBuilder
    private var memorySection: some View {
        Section {
            Toggle("Página de recuerdo", isOn: Binding(
                get: { guests.board.sharesMemory }, set: { guests.setSharesMemory($0) }
            ))
            if guests.board.sharesMemory {
                Toggle("Mostrar su código en la pantalla", isOn: Binding(
                    get: { guests.showsMemoryCode }, set: { guests.setShowsMemoryCode($0) }
                ))
                LabeledContent("Pistas que han sonado", value: "\(guests.played.count)")
            }
        } header: {
            HUDHeader("Recuerdo de la fiesta")
        } footer: {
            Text("Una página con lo que sonó, lo más pedido, los mensajes y las fotos de la pantalla. Los invitados la abren con el código mientras sigan en la wifi; cuenta desde que activaste la página de invitados.")
        }
    }
}
