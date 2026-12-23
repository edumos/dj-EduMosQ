import AudioEngine
import SwiftUI

@main
struct CabinaApp: App {
    @State private var mixer = MixerEngine()

    var body: some Scene {
        WindowGroup {
            MixScreen()
                .environment(mixer)
                .preferredColorScheme(.dark)
        }
    }
}
