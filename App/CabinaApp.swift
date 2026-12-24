import AudioEngine
import SwiftUI

@main
struct CabinaApp: App {
    @State private var mixer = MixerEngine()
    @State private var library = LibraryModel()
    @State private var controllers = ControllerCoordinator()
    @State private var automix = AutomixController()

    var body: some Scene {
        WindowGroup {
            MixScreen()
                .environment(mixer)
                .environment(library)
                .environment(controllers)
                .environment(automix)
                .task {
                    library.attach(to: mixer)
                    controllers.start(mixer: mixer, library: library)
                    automix.attach(mixer: mixer, library: library)
                }
                .preferredColorScheme(.dark)
        }
    }
}
