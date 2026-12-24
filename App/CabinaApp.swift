import AudioEngine
import SwiftUI

@main
struct CabinaApp: App {
    @State private var mixer = MixerEngine()
    @State private var library = LibraryModel()
    @State private var controllers = ControllerCoordinator()

    var body: some Scene {
        WindowGroup {
            MixScreen()
                .environment(mixer)
                .environment(library)
                .environment(controllers)
                .task {
                    library.attach(to: mixer)
                    controllers.start(mixer: mixer, library: library)
                }
                .preferredColorScheme(.dark)
        }
    }
}
