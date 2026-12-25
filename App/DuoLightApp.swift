import DuoCore
import SwiftUI

@main
struct DuoLightApp: App {
    @UIApplicationDelegateAdaptor private var delegate: Delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(Model.shared)
                .environment(Model.shared.player)
                .preferredColorScheme(.dark)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
        .onChange(of: phase) { _, now in
            switch now {
            case .background: Model.shared.player.pause(); Model.shared.rest()
            case .active: Model.shared.player.resume(); Model.shared.wake()
            default: break
            }
        }
    }
}

final class Delegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        GameStream.startLogging()
        return true
    }
    /// Games are wide, so on the phone they lie on their side, whatever the rotation lock says. Half folded, the device stands
    /// as it likes: the fold decides.
    @MainActor private static var onItsSide = false
    @MainActor static func turn(_ side: Bool) {
        guard side != onItsSide else { return }
        onItsSide = side
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes where scene.session.role == .windowApplication {
            for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            // A wish stays until the next one, so letting go is a wish too.
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: side ? .landscape : .all)) { Log.shared.add("Turning: \($0.localizedDescription)") }
            if Staging.isOn { print("TURN \(side ? "on its side" : "free"), now \(scene.effectiveGeometry.interfaceOrientation.rawValue), \(scene.windows.count) windows") }
        }
    }
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.onItsSide ? .landscape : .all }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowExternalDisplayNonInteractive { configuration.delegateClass = BigDisplay.self }
        return configuration
    }
}

/// The display on the end of the iPad's cable. While a game runs it has the game, and the iPad has the controls.
final class BigDisplay: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let screen = scene.screen
        // Only for more pixels: among equals the system's own choice stands, as a mode doesn't say how fast it is.
        func area(_ mode: UIScreenMode?) -> CGFloat { mode.map { $0.size.width * $0.size.height } ?? 0 }
        if let best = screen.availableModes.max(by: { area($0) < area($1) }), area(best) > area(screen.currentMode) { screen.currentMode = best }
        screen.overscanCompensation = .none
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: BigDisplayView().environment(Model.shared).environment(Model.shared.player).preferredColorScheme(.dark))
        window.isHidden = false
        self.window = window
        Model.shared.bigDisplay = true
        let size = screen.currentMode?.size ?? .zero
        Log.shared.add("Big display: \(Int(size.width)) x \(Int(size.height)) at \(screen.maximumFramesPerSecond) Hz, HDR headroom \(String(format: "%.1f", screen.potentialEDRHeadroom)), \(screen.availableModes.count) modes")
    }
    func sceneDidDisconnect(_ scene: UIScene) { window = nil; Model.shared.bigDisplay = false }
}

struct BigDisplayView: View {
    @Environment(Player.self) private var player
    var body: some View {
        ZStack {
            Color.black
            if player.phase == .idle { Text("DuoLight").font(.system(size: 90, weight: .bold).width(.expanded)).foregroundStyle(.white.opacity(0.25)) }
            else { GameOnScreen(screen: .display) }
        }.ignoresSafeArea()
    }
}

struct RootView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player

    private var onItsSide: Bool {
        if UIDevice.current.userInterfaceIdiom == .pad { return Staging.isOn }
        return player.phase != .idle && model.hinge != .half && !Staging.onTable
    }

    var body: some View {
        ZStack {
            if player.phase == .idle { HomeView().transition(.opacity) } else { PlayView().transition(.opacity) }
        }
        .animation(.smooth(duration: 0.35), value: player.phase == .idle)
        .background(.black)
        .onChange(of: onItsSide, initial: true) { Delegate.turn(onItsSide) }
        .onHingeChange { _, new in model.fold(to: new.hinge.map { $0.status == .closed ? .closed : $0.status == .partiallyOpen ? .half : .open }) }
    }
}
