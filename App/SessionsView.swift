import AudioEngine
import MusicLibrary
import SwiftUI

/// Recorded sessions: play one back, record it again or delete it.
struct SessionsView: View {
    @Environment(SessionController.self) private var sessions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HUDList {
            if let error = sessions.lastError {
                Text(error).foregroundStyle(.red)
            }
            if sessions.sessions.isEmpty {
                Text("Aún no hay sesiones. Pulsa REC mientras mezclas: además del audio se guarda cada movimiento, y aquí podrás repetir la mezcla en los decks.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sessions.sessions) { session in
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                    Text("\(Self.clock(session.duration)) · \(session.events.count) movimientos")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(sessions.trackTitles(of: session).joined(separator: " → "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    HStack {
                        Button("Repetir", systemImage: "play.fill") {
                            sessions.replay(session, recordingAudio: false)
                            dismiss()
                        }
                        Button("Repetir y grabar", systemImage: "record.circle") {
                            sessions.replay(session, recordingAudio: true)
                            dismiss()
                        }
                    }
                    .buttonStyle(.neon)
                    .disabled(sessions.replaying != nil)
                }
                .padding(.vertical, 4)
                .swipeActions {
                    Button("Eliminar", systemImage: "trash", role: .destructive) { sessions.delete(session) }
                }
            }
            Section {
                EmptyView()
            } footer: {
                Text("Al repetir una sesión puedes tomar el control en cualquier momento y seguir tú desde ahí. No se reproducen el scratch ni el sampler.")
            }
        }
        .navigationTitle("Sesiones")
        .manualHelp("grabar")
        .onAppear { sessions.reload() }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Shown over the mix while a session plays back.
struct ReplayBanner: View {
    @Environment(SessionController.self) private var sessions

    var body: some View {
        if let session = sessions.replaying {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath")
                if sessions.isPreparingReplay {
                    Text("Preparando la sesión…")
                } else {
                    Text("Repitiendo \(SessionsView.clock(sessions.replayElapsed)) / \(SessionsView.clock(session.duration))")
                        .monospacedDigit()
                }
                Button("Tomar el control") { sessions.takeOver() }
                    .buttonStyle(.borderedProminent)
                    .disabled(sessions.isPreparingReplay)
                Button("Detener") { sessions.stopReplay() }
                    .buttonStyle(.neon)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.top, 6)
        }
    }
}
