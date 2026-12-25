import AudioEngine
import SwiftUI

@main
struct CabinaApp: App {
    @State private var mixer = MixerEngine()
    @State private var library = LibraryModel()
    @State private var controllers = ControllerCoordinator()
    @State private var automix = AutomixController()
    @State private var transition = TransitionAssistant()
    @State private var sessions = SessionController()

    var body: some Scene {
        WindowGroup {
            MixScreen()
                .environment(mixer)
                .environment(library)
                .environment(controllers)
                .environment(automix)
                .environment(transition)
                .environment(sessions)
                .task {
                    library.attach(to: mixer)
                    controllers.start(mixer: mixer, library: library)
                    automix.attach(mixer: mixer, library: library)
                    transition.attach(mixer: mixer)
                    sessions.attach(mixer: mixer, library: library)
                }
                .preferredColorScheme(.dark)
        }
    }
}
