import AudioEngine
import SwiftUI

@main
struct CabinaApp: App {
    @State private var mixer = MixerEngine()
    @State private var library = LibraryModel()

    var body: some Scene {
        WindowGroup {
            MixScreen()
                .environment(mixer)
                .environment(library)
                .task { library.attach(to: mixer) }
                .preferredColorScheme(.dark)
        }
    }
}
