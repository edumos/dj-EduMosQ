import AudioEngine
import SwiftUI
import UIKit

/// Everything the app keeps alive for as long as it runs. Shared by the main
/// window and by the window on an external screen.
@MainActor
final class AppModel {
    static let shared = AppModel()

    let mixer = MixerEngine()
    let library = LibraryModel()
    let controllers = ControllerCoordinator()
    let automix = AutomixController()
    let transition = TransitionAssistant()
    let sessions = SessionController()
    let coach = CoachController()
    let stage = StageController()
    let guests = GuestController()
    let chorus = ChorusController()
    let safety = SafetyController()
    let night = NightPlanController()
    let stemShow = StemShowController()
    let skins = SkinController()
    private var isAttached = false

    /// Connects the parts to each other. Safe to call more than once.
    func attach() {
        guard !isAttached else { return }
        isAttached = true
        library.attach(to: mixer)
        controllers.start(mixer: mixer, library: library)
        automix.attach(mixer: mixer, library: library)
        transition.attach(mixer: mixer)
        sessions.attach(mixer: mixer, library: library)
        coach.attach(mixer: mixer)
        stage.attach(mixer: mixer, library: library, automix: automix)
        guests.attach(mixer: mixer, library: library, stage: stage)
        chorus.attach(mixer: mixer, stage: stage, library: library)
        automix.sessions = sessions
        guests.chorus = chorus
        night.attach(library: library, automix: automix)
        stemShow.attach(mixer: mixer, stage: stage)
        safety.attach(mixer: mixer, library: library, automix: automix, sessions: sessions)
        sessions.isAutomixRunning = { [weak automix] in automix?.isRunning ?? false }
    }
}

/// Gives the window on a television or projector its own content, instead of
/// a copy of the iPad's screen.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        if connectingSceneSession.role == .windowExternalDisplayNonInteractive {
            configuration.delegateClass = ExternalSceneDelegate.self
        }
        return configuration
    }
}

/// The window on the external screen: the show for the audience.
final class ExternalSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let model = AppModel.shared
        model.attach()
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(
            rootView: StageScreen(compensatesDelay: true)
                .environment(model.stage)
                .preferredColorScheme(.dark)
        )
        window.isHidden = false
        self.window = window
        model.stage.setExternalConnected(true)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        AppModel.shared.stage.setExternalConnected(false)
    }
}

@main
struct CabinaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = AppModel.shared

    init() {
        SkinController.dressSystemControls()
    }

    var body: some Scene {
        WindowGroup {
            Skinned { MixScreen() }
                .environment(model.skins)
                .environment(model.mixer)
                .environment(model.library)
                .environment(model.controllers)
                .environment(model.automix)
                .environment(model.transition)
                .environment(model.sessions)
                .environment(model.coach)
                .environment(model.stage)
                .environment(model.guests)
                .environment(model.chorus)
                .environment(model.safety)
                .environment(model.night)
                .environment(model.stemShow)
                .task { model.attach() }
                .modifier(KeepsScreenAwake())
                .overlay { BootSequence() }
                .preferredColorScheme(.dark)
        }
    }
}

/// A DJ cannot have the iPad go to sleep in the middle of a set: while the
/// app is in front, the screen stays on unless the user turns this off.
private struct KeepsScreenAwake: ViewModifier {
    @AppStorage("keepsScreenAwake") private var isOn = true
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onAppear { apply() }
            .onChange(of: isOn) { apply() }
            .onChange(of: phase) { apply() }
    }

    private func apply() {
        UIApplication.shared.isIdleTimerDisabled = isOn
        // Back in front: if a call or an alarm kept the sound, take it back.
        if phase == .active { AppModel.shared.safety.appBecameActive() }
    }
}
