import DuoCore
import SwiftUI

@main
final class Delegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        GameStream.startLogging()
        return true
    }
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = session.role == .windowExternalDisplayNonInteractive ? BigDisplay.self : MainWindow.self
        return configuration
    }
}

/// The app's own window. Made by hand, because only a view controller can say, and take back, which way up a game lies.
final class MainWindow: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = Front(rootView: AnyView(RootView().environment(Model.shared).environment(Model.shared.player).preferredColorScheme(.dark)))
        window.backgroundColor = .black
        window.makeKeyAndVisible()
        self.window = window
    }
    func sceneDidBecomeActive(_ scene: UIScene) { Model.shared.player.resume(); Model.shared.wake() }
    func sceneDidEnterBackground(_ scene: UIScene) { Model.shared.player.pause(); Model.shared.rest() }
}

/// Games are wide, so on the phone they lie on their side, whatever the rotation lock says. Half folded, the device stands as
/// it likes: the fold decides.
final class Front: UIHostingController<AnyView> {
    private static weak var shared: Front?
    private var onItsSide = false

    static func turn(_ side: Bool) {
        guard let front = shared, side != front.onItsSide else { return }
        front.onItsSide = side
        front.setNeedsUpdateOfSupportedInterfaceOrientations()
        // Opened out of the laptop's position, the system leaves things upright until the device is moved.
        if side { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let scene = front.view.window?.windowScene, front.onItsSide, scene.effectiveGeometry.interfaceOrientation.isPortrait else { return }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { Log.shared.add("Turning: \($0.localizedDescription)") }
        } }
        if Staging.isOn {
            func now() -> Int { front.view.window?.windowScene?.effectiveGeometry.interfaceOrientation.rawValue ?? -1 }
            let before = now()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { print("TURN \(side ? "on its side" : "free"): \(before), then \(now())") }
        }
    }

    override func viewDidLoad() { super.viewDidLoad(); Front.shared = self }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { onItsSide ? .landscape : .all }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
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
        .onChange(of: onItsSide, initial: true) { Front.turn(onItsSide) }
        .onHingeChange { _, new in model.fold(to: new.hinge.map { $0.status == .closed ? .closed : $0.status == .partiallyOpen ? .half : .open }) }
    }
}
