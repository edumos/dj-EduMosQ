import AudioEngine
import SwiftUI
import UIKit

@main
struct CabinaApp: App {
    @State private var mixer = MixerEngine()
    @State private var library = LibraryModel()
    @State private var controllers = ControllerCoordinator()
    @State private var automix = AutomixController()
    @State private var transition = TransitionAssistant()
    @State private var sessions = SessionController()
    @State private var coach = CoachController()

    init() {
        // Segmented pickers follow the theme everywhere.
        let segmented = UISegmentedControl.appearance()
        segmented.selectedSegmentTintColor = UIColor(Neon.violet)
        segmented.setTitleTextAttributes([.foregroundColor: UIColor.black], for: .selected)
        segmented.setTitleTextAttributes([.foregroundColor: UIColor(white: 0.78, alpha: 1)], for: .normal)
    }

    var body: some Scene {
        WindowGroup {
            MixScreen()
                .environment(mixer)
                .environment(library)
                .environment(controllers)
                .environment(automix)
                .environment(transition)
                .environment(sessions)
                .environment(coach)
                .task {
                    library.attach(to: mixer)
                    controllers.start(mixer: mixer, library: library)
                    automix.attach(mixer: mixer, library: library)
                    transition.attach(mixer: mixer)
                    sessions.attach(mixer: mixer, library: library)
                    coach.attach(mixer: mixer)
                }
                .overlay { BootSequence() }
                .preferredColorScheme(.dark)
                .tint(Neon.violet)
        }
    }
}
