import AVFoundation
import DuoCore
import SwiftUI

@main
final class Delegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        GameStream.startLogging()
        FigureStyle.move()
        return true
    }
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // A big display has its own: see Front.
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = MainWindow.self
        return configuration
    }
}

/// The app's own window. Made by hand, because only a view controller can say, and take back, which way up a game lies.
final class MainWindow: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = Front(rootView: AnyView(Shaded { RootView() }.environment(Model.shared).environment(Model.shared.player)))
        window.backgroundColor = .systemBackground
        window.makeKeyAndVisible()
        self.window = window
        ScreenLight.recover(scene.screen)
        look(at: scene)
    }
    func windowScene(_ scene: UIWindowScene, didUpdateEffectiveGeometry before: UIWindowScene.Geometry) { look(at: scene) }
    /// An iPad gives a display a desktop of its own, and DuoLight's window can be moved there. Then the game is on the big display, and counts as such.
    private func look(at scene: UIWindowScene) {
        let isAway = UIDevice.current.userInterfaceIdiom == .pad && scene.screen != UIScreen.main
        guard isAway != Model.shared.isOnDisplay else { return }
        Model.shared.isOnDisplay = isAway
        if isAway { Model.shared.player.bigScreen = scene.screen }
        Log.shared.add(isAway ? "The window is on a big display: \(Int(scene.screen.nativeBounds.width)) x \(Int(scene.screen.nativeBounds.height)) at \(scene.screen.maximumFramesPerSecond) Hz, \(BigDisplay.hdrWords(scene.screen))" : "The window is back on the iPad")
    }
    func sceneDidBecomeActive(_ scene: UIScene) { Model.shared.player.light.back(); Model.shared.player.resume(); Model.shared.wake() }
    func sceneWillResignActive(_ scene: UIScene) { Model.shared.player.light.away() }
    func sceneDidEnterBackground(_ scene: UIScene) { Model.shared.player.light.leave(); Model.shared.player.pause(); Model.shared.rest() }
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
        if Staging.isOn {
            func now() -> Int { front.view.window?.windowScene?.effectiveGeometry.interfaceOrientation.rawValue ?? -1 }
            let before = now()
            // An iPad goes by how it is held, and a simulated one stands upright.
            if side { front.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { print("TURN refused: \($0.localizedDescription)") } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { print("TURN \(side ? "on its side" : "free"): \(before), then \(now())") }
        }
    }

    /// What has the system give a connected display to DuoLight. Without it the display shows what this device shows, or an iPad's desktop.
    private var display: UISceneAccessoryRegistration?

    override func viewDidLoad() {
        super.viewDidLoad()
        Front.shared = self
        let configuration = UISceneConfiguration()
        configuration.delegateClass = BigDisplay.self
        let registration = registerSceneAccessory(UISceneAccessory.externalNonInteractive(sceneConfiguration: configuration))
        registration.isEnabled = false
        display = registration
        Model.shared.player.awaitsDisplay = { Front.isDisplayComing }
        setNeedsUpdateProperties()
    }

    /// Whether there is a display is something that UIKit says here, and tells again when it changes.
    override func updateProperties() {
        super.updateProperties()
        let there = display?.isAvailable == true
        if Model.shared.displayAvailable != there { Model.shared.displayAvailable = there }
    }

    /// The display is only wanted for a game. Before and after it belongs to the system, as an iPad's second desktop for instance.
    static func wantDisplay(_ yes: Bool) {
        guard let display = shared?.display, display.isEnabled != yes else { return }
        display.isEnabled = yes
        if yes, display.isAvailable { Log.shared.add("There is a big display, and it was asked for") }
    }
    /// A display is wanted and there, so it is about to have the game if it doesn't already.
    private static var isDisplayComing: Bool { shared?.display.map { $0.isEnabled && $0.isAvailable } == true || Model.shared.bigDisplay || Model.shared.isOnDisplay }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { onItsSide ? .landscape : .all }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}

/// The display on the end of the cable. While a game runs it has the game, and this device has the controls.
final class BigDisplay: UIResponder, UIWindowSceneDelegate {
    /// The one in use. After a return to the app, the last one may only say goodbye once the next is there.
    private static weak var current: BigDisplay?
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let screen = scene.screen
        Self.say(screen, "Big display")
        Log.shared.add("Big display: \(Self.hdrWords(screen))")
        screen.overscanCompensation = .none
        if ModeTest.shared.isRunning { ModeTest.shared.came(scene); return }
        // The mode can only be chosen before there is a window.
        Task { [weak self, weak scene] in
            await Self.settle(Model.shared.player.displayHeight, on: screen)
            guard let self, let scene, scene.activationState != .unattached else { return }
            self.open(scene)
        }
    }

    private func open(_ scene: UIWindowScene) {
        let screen = scene.screen
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Shaded { BigDisplayView() }.environment(Model.shared).environment(Model.shared.player).preferredColorScheme(.dark))
        window.isHidden = false
        self.window = window
        Self.current = self
        Model.shared.bigDisplay = true
        Model.shared.player.displayWish = { [weak screen] height in if let screen { Self.take(height, on: screen) } }
    }

    /// Gives the display to the video layer alone, or back to the window with everything else.
    static func straight(_ yes: Bool) {
        guard let window = current?.window, let scene = window.windowScene else { StraightWay.shared.close(); return }
        if yes { StraightWay.shared.open(on: scene) } else { StraightWay.shared.close() }
        window.isHidden = yes
    }

    /// Chooses the mode, also if it is the one that there is. UIKit takes a choice only before there is a window.
    private static func settle(_ height: Int?, on screen: UIScreen) async {
        let size = { (mode: UIScreenMode) in Size(Int(mode.size.width), Int(mode.size.height)) }
        guard let wanted = DisplayMode.choose(screen.availableModes.map(size), current: screen.currentMode.map(size), height: height) else { return }
        let isExact = { DisplayMode.isExact(wanted, points: (Double(screen.bounds.width), Double(screen.bounds.height)), scale: Double(screen.scale)) }
        guard screen.currentMode.map(size) != wanted || !isExact(), let mode = screen.availableModes.first(where: { size($0) == wanted }) else { return }
        screen.currentMode = mode
        // Until the system has followed, but not for long: the game waits for the display.
        for _ in 0..<8 where screen.currentMode.map(size) != wanted || !isExact() { try? await Task.sleep(for: .milliseconds(100)) }
        say(screen, "Display mode chosen, \(isExact() ? "exact" : "still shrunk")")
    }

    /// The mode for a picture of this height: see `DisplayMode`.
    private static func take(_ height: Int?, on screen: UIScreen) {
        let size = { (mode: UIScreenMode) in Size(Int(mode.size.width), Int(mode.size.height)) }
        // Among equals the one that is there stays, as a mode doesn't say how fast it is.
        guard let current = screen.currentMode, let wanted = DisplayMode.choose(screen.availableModes.map(size), current: size(current), height: height),
              wanted != size(current), let mode = screen.availableModes.first(where: { size($0) == wanted }) else { return }
        screen.currentMode = mode
        Log.shared.add("Display mode asked for: \(wanted.text)")
        Task { @MainActor [weak screen] in
            try? await Task.sleep(for: .seconds(1))
            if let screen { say(screen, "A second later") }
        }
    }

    /// What may tell whether a display shows HDR, for reports.
    static func hdrWords(_ screen: UIScreen) -> String {
        String(format: "HDR headroom %.2f possible, %.2f now", screen.potentialEDRHeadroom, screen.currentEDRHeadroom)
            + ", eligible for HDR playback: \(AVPlayer.eligibleForHDRPlayback), HDR modes \(AVPlayer.availableHDRModes.rawValue)"
    }

    /// Everything that the system says about a display, for reports.
    static func say(_ screen: UIScreen, _ when: String) {
        func words(_ size: CGSize) -> String { "\(Int(size.width)) x \(Int(size.height))" }
        let modes = screen.availableModes.map { words($0.size) }.joined(separator: ", ")
        Log.shared.add("\(when): modes \(modes). Preferred \(screen.preferredMode.map { words($0.size) } ?? "none"), current \(screen.currentMode.map { words($0.size) } ?? "none"), bounds \(words(screen.bounds.size)) at \(screen.scale), native \(words(screen.nativeBounds.size)) at \(screen.nativeScale), \(screen.maximumFramesPerSecond) Hz, HDR headroom \(String(format: "%.1f", screen.potentialEDRHeadroom))")
    }
    func sceneDidDisconnect(_ scene: UIScene) {
        ModeTest.shared.went(scene)
        window = nil
        guard Self.current === self else { return }
        StraightWay.shared.close()
        Self.current = nil
        Model.shared.bigDisplay = false
        Model.shared.player.displayWish = { _ in }
    }
}

/// What a big display shows: the game and everything that belongs to it.
struct BigDisplayView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        GeometryReader { space in
            let by = DisplayMode.enlargement(width: space.size.width, height: space.size.height), deck = model.deck
            ZStack {
                Color.black
                if player.phase == .idle { Text("DuoLight").font(.system(size: 90, weight: .bold).width(.expanded)).foregroundStyle(.white.opacity(0.25)) }
                else {
                    GameOnScreen(screen: .display, deck: deck).modifier(OverGame(deck: deck, big: by))
                    // Nothing lies over the game while there is nothing to say.
                    if player.phase != .playing { Enlarged(by: by) { GameStatus(actions: false) } }
                    if deck.isLeaving { Enlarged(by: by) { LeaveRing() }.transition(.opacity) }
                }
            }
            .animation(.smooth(duration: 0.28), value: deck.open)
            .animation(.smooth(duration: 0.15), value: deck.isLeaving)
        }.ignoresSafeArea()
    }
}

struct RootView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player

    /// Only while there is nothing to say over the game, as nothing else is on the display then. Asked here, as the display's own window is hidden.
    private var goesStraight: Bool {
        model.bigDisplay && player.phase == .playing && !player.sample && !model.deck.isLeaving && player.setup.choice(.output) == "direct" && player.plan.map { $0.codec != .pyrowave } == true
    }

    private var onItsSide: Bool {
        if UIDevice.current.userInterfaceIdiom == .pad { return Staging.isOn }
        // With the game on a big display, the page for fingers can be held either way.
        return player.phase != .idle && model.hinge != .half && !Staging.onTable && !model.bigDisplay
    }

    var body: some View {
        ZStack {
            // Over a game everything is made for the dark: what lies on it has to be readable on any picture.
            if player.phase == .idle { HomeView().transition(.opacity) } else { PlayView().environment(\.colorScheme, .dark).transition(.opacity) }
        }
        .animation(.smooth(duration: 0.35), value: player.phase == .idle)
        .background(player.phase == .idle ? Color(uiColor: .systemBackground) : .black)
        .onChange(of: onItsSide, initial: true) { Front.turn(onItsSide) }
        .onChange(of: player.phase == .idle, initial: true) { Front.wantDisplay(player.phase != .idle) }
        .onChange(of: goesStraight, initial: true) { BigDisplay.straight(goesStraight) }
        .onChange(of: model.bigDisplay && player.needsOtherCodec) { _, needs in if needs { player.sayOtherCodec() } }
        .onHingeChange { _, new in model.fold(to: new.hinge.map { $0.status == .closed ? .closed : $0.status == .partiallyOpen ? .half : .open }) }
    }
}
