import SwiftUI

/// The welcome tour: what a person who has never used a DJ app needs to
/// know to get music playing, one card at a time, pointing at the buttons.
enum Tour {
    /// A button of the bottom bar a step points at.
    enum Spot { case library, automix, stage, settings, help }

    struct Step {
        var icon: String
        var title: String
        var text: String
        var spot: Spot?
    }

    static let steps: [Step] = [
        Step(
            icon: "sparkles", title: String(localized: "Bienvenido a tu cabina"),
            text: String(localized: "En un minuto te enseño lo imprescindible para poner música. Puedes saltarlo ahora y repetirlo cuando quieras desde el engranaje.")
        ),
        Step(
            icon: "music.note.list", title: String(localized: "Primero, tu música"),
            text: String(localized: "Toca Biblioteca y luego el botón + para traer canciones desde Archivos. La app las analiza sola: tempo, tonalidad y compás."),
            spot: .library
        ),
        Step(
            icon: "circle.circle", title: String(localized: "Dos decks, una mezcla"),
            text: String(localized: "Cada círculo grande es un deck: el A a la izquierda y el B a la derecha. En la biblioteca, toca una canción para cargarla en el deck libre y pulsa PLAY para que suene.")
        ),
        Step(
            icon: "arrow.left.arrow.right", title: String(localized: "Pasa de una canción a otra"),
            text: String(localized: "Con una sonando, carga otra en el otro deck, pulsa SYNC para igualar la velocidad y dale a PLAY. Luego mueve el crossfader, la barra horizontal del centro, de un lado al otro. El copiloto de arriba te dice cuándo.")
        ),
        Step(
            icon: "wand.and.stars", title: String(localized: "O deja que mezcle sola"),
            text: String(localized: "Automix mezcla una lista entera como lo haría un DJ. Se pone en marcha desde la biblioteca, con el botón Automix de la lista que quieras."),
            spot: .automix
        ),
        Step(
            icon: "tv", title: String(localized: "La fiesta en la tele"),
            text: String(localized: "Pantalla manda el espectáculo a una tele o un proyector y abre la página para que los invitados pidan canciones, voten y manden fotos desde su móvil."),
            spot: .stage
        ),
        Step(
            icon: "lifepreserver", title: String(localized: "Nada te deja en silencio"),
            text: String(localized: "Si la música se va a acabar, la batería baja o el sonido se corta, la app avisa y actúa sola. Se ajusta en el engranaje, en A prueba de fiesta."),
            spot: .settings
        ),
        Step(
            icon: "questionmark.circle", title: String(localized: "¿Dudas? Pulsa el ?"),
            text: String(localized: "El botón ? abre el manual: cada función explicada paso a paso, con ejemplos. Y en cada pantalla hay otro ? que va directo a su capítulo."),
            spot: .help
        ),
    ]
}

/// The card of the tour's current step, over the decks.
struct TourCard: View {
    /// The step on screen; nil when the tour is not running.
    @Binding var index: Int?

    var body: some View {
        if let index, Tour.steps.indices.contains(index) {
            let step = Tour.steps[index]
            let isLast = index == Tour.steps.count - 1
            ZStack {
                // Dims the booth, leaving the bottom bar readable.
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 16) {
                    Image(systemName: step.icon)
                        .font(.system(size: 40))
                        .foregroundStyle(Neon.cyan)
                        .neonGlow(Neon.cyan, radius: 8)
                        .accessibilityHidden(true)
                    Text(step.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Neon.ice)
                        .multilineTextAlignment(.center)
                    Text(step.text)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if step.spot != nil {
                        Label("Mira el botón que parpadea en la barra de abajo", systemImage: "arrow.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Neon.amber)
                    }
                    HStack(spacing: 12) {
                        if index > 0 {
                            Button("Atrás") { self.index = index - 1 }
                                .buttonStyle(.neon)
                        }
                        Button(isLast ? String(localized: "Empezar") : String(localized: "Siguiente")) {
                            self.index = isLast ? nil : index + 1
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Neon.violet)
                        if !isLast {
                            Button("Saltar") { self.index = nil }
                                .buttonStyle(.neon)
                        }
                    }
                    .font(.headline)
                    Text(verbatim: "\(index + 1) / \(Tour.steps.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(26)
                .frame(maxWidth: 460)
                .background(Neon.sheet, in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Neon.cyan.opacity(0.6), lineWidth: 1))
                .padding(20)
            }
            .transition(.opacity)
        }
    }
}

/// Makes a button of the bottom bar blink while the tour points at it.
private struct TourSpotlight: ViewModifier {
    let isOn: Bool
    @State private var pulses = false

    func body(content: Content) -> some View {
        content.overlay {
            if isOn {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Neon.amber, lineWidth: 2.5)
                    .padding(-4)
                    .opacity(pulses ? 1 : 0.25)
                    .neonGlow(Neon.amber, radius: 6)
                    .allowsHitTesting(false)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { pulses = true }
                    }
                    .onDisappear { pulses = false }
            }
        }
    }
}

extension View {
    func tourSpot(_ spot: Tour.Spot, step index: Int?) -> some View {
        let current = index.flatMap { Tour.steps.indices.contains($0) ? Tour.steps[$0].spot : nil }
        return modifier(TourSpotlight(isOn: current == spot))
    }
}
