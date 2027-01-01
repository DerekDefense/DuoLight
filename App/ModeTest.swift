import DuoCore
import Observation
import UIKit

/// Goes through a connected display's modes and writes down how large the system draws in each. An iPad can put the picture for a display together
/// larger than the display and then shrink it. Where that isn't by a whole number, no line of one pixel stays even, whatever DuoLight draws. Which
/// mode is exact, if any, only the device with that display can tell.
@MainActor @Observable final class ModeTest {
    static let shared = ModeTest()

    struct Found: Identifiable {
        let id: Int
        let asked: Size
        let got: Size?
        let drawn: Size
        var wasTaken: Bool { got == asked }
        var isExact: Bool { got == drawn }
        var words: String {
            guard let got else { return "The display says nothing" }
            if !wasTaken { return "Not taken, it stays at \(got.text)" }
            return isExact ? "Exact" : String(format: "Drawn at %@, %.2f times as wide", drawn.text, Double(drawn.width) / Double(max(got.width, 1)))
        }
    }

    private(set) var isRunning = false
    private(set) var step = 0
    private(set) var steps = 0
    private(set) var found: [Found] = []
    private(set) var note: String?
    /// The display's scene can go and come again when its mode changes.
    @ObservationIgnored private weak var scene: UIWindowScene?
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var work: Task<Void, Never>?

    func start() {
        guard !isRunning, Model.shared.player.phase == .idle else { return }
        isRunning = true
        step = 0; steps = 0; found = []; note = nil
        UIApplication.shared.isIdleTimerDisabled = true
        Log.shared.add("Display modes: the test begins")
        work = Task { await run() }
        Front.wantDisplay(true)
    }
    func stop() { work?.cancel() }

    func came(_ scene: UIWindowScene) { self.scene = scene }
    func went(_ scene: UIScene) { if self.scene === scene { self.scene = nil; window = nil } }

    private func run() async {
        var home: UIScreenMode?
        if let screen = await display() {
            home = screen.currentMode
            BigDisplay.say(screen, "Display modes, before")
            let trials = DisplayMode.trials(screen.availableModes.map { Self.size($0) }, current: Self.now(screen))
            steps = trials.count
            for (index, wanted) in trials.enumerated() {
                step = index + 1
                guard let screen = await display(), !Task.isCancelled else { break }
                await show(wanted, on: screen)
            }
        }
        if Task.isCancelled { note = "Stopped." } else if found.isEmpty || found.count < steps { note = "The display went away before the end." }
        Log.shared.add("Display modes: \(note ?? "done"), \(found.filter { $0.wasTaken && $0.isExact }.count) of \(found.count) exact")
        window = nil
        if let screen = scene?.screen, let home { screen.currentMode = home }
        // In a task of its own, as this one may have been stopped and then waits for nothing.
        await Task { try? await Task.sleep(for: .seconds(1)) }.value
        UIApplication.shared.isIdleTimerDisabled = false
        isRunning = false
        Front.wantDisplay(false)
        if Model.shared.player.phase != .idle {      // a game has begun meanwhile, and wants the display with its own window
            try? await Task.sleep(for: .milliseconds(500))
            Front.wantDisplay(true)
        }
    }

    /// The display, or nil if it doesn't come within a few seconds.
    private func display() async -> UIScreen? {
        for _ in 0..<60 where scene == nil && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        return scene?.screen
    }

    private func show(_ wanted: Size, on first: UIScreen) async {
        // UIKit takes a mode only while the screen has no window.
        window = nil
        try? await Task.sleep(for: .milliseconds(200))
        if let mode = first.availableModes.first(where: { Self.size($0) == wanted }) { first.currentMode = mode }
        // The display needs a moment, and its scene may be a new one afterwards.
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled, let screen = await display(), let scene else { return }
        Log.shared.add("Display modes, \(step) of \(steps): asked for \(wanted.text). \(Self.words(screen)), without a window")
        let window = UIWindow(windowScene: scene), page = Pattern(Self.now(screen) ?? wanted)
        window.rootViewController = page
        window.isHidden = false
        self.window = window
        page.say("\(step) of \(steps)", "Asked for \(wanted.text)")
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }
        let result = Found(id: step, asked: wanted, got: Self.now(screen), drawn: Self.drawn(screen))
        found.append(result)
        page.say("\(step) of \(steps): \(wanted.text)", result.words)
        Log.shared.add("Display modes, \(step) of \(steps): \(Self.words(screen)), with a window of \(Int(window.bounds.width)) x \(Int(window.bounds.height)) at \(window.traitCollection.displayScale). \(result.words)")
        try? await Task.sleep(for: .seconds(4))
    }

    private static func size(_ mode: UIScreenMode) -> Size { Size(Int(mode.size.width), Int(mode.size.height)) }
    private static func now(_ screen: UIScreen) -> Size? { screen.currentMode.map { size($0) } }
    private static func drawn(_ screen: UIScreen) -> Size { DisplayMode.drawn(points: (Double(screen.bounds.width), Double(screen.bounds.height)), scale: Double(screen.scale)) }
    private static func words(_ screen: UIScreen) -> String {
        "Mode \(now(screen)?.text ?? "none"), \(Int(screen.bounds.width)) x \(Int(screen.bounds.height)) points at \(screen.scale), native \(Int(screen.nativeBounds.width)) x \(Int(screen.nativeBounds.height)) at \(screen.nativeScale), \(screen.maximumFramesPerSecond) Hz"
    }
}

/// Lines and checks of a single pixel of the mode, all over the display. They are even only if nothing makes them larger or smaller on the way.
private final class Pattern: UIViewController {
    private let size: Size
    private let title1 = UILabel()
    private let title2 = UILabel()

    init(_ size: Size) { self.size = size; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let picture = UIImageView(image: Self.lines(size).map { UIImage(cgImage: $0) })
        picture.contentMode = .scaleToFill
        picture.backgroundColor = .black
        view = picture
        let plate = UIStackView(arrangedSubviews: [title1, title2])
        plate.axis = .vertical
        plate.alignment = .center
        plate.spacing = 12
        plate.isLayoutMarginsRelativeArrangement = true
        plate.layoutMargins = UIEdgeInsets(top: 30, left: 50, bottom: 30, right: 50)
        plate.backgroundColor = .black
        plate.translatesAutoresizingMaskIntoConstraints = false
        for label in [title1, title2] { label.textColor = .white; label.adjustsFontSizeToFitWidth = true }
        picture.addSubview(plate)
        NSLayoutConstraint.activate([plate.centerXAnchor.constraint(equalTo: picture.centerXAnchor), plate.centerYAnchor.constraint(equalTo: picture.centerYAnchor),
                                     plate.widthAnchor.constraint(lessThanOrEqualTo: picture.widthAnchor, multiplier: 0.8)])
    }

    /// As large on every mode, whatever its number of points is.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        title1.font = .systemFont(ofSize: view.bounds.height / 18, weight: .bold)
        title2.font = .systemFont(ofSize: view.bounds.height / 28)
    }

    func say(_ first: String, _ second: String) {
        loadViewIfNeeded()
        title1.text = first
        title2.text = second
    }

    /// Above: lines that stand, and lines that lie. Below: checks, and lines of two pixels.
    private static func lines(_ size: Size) -> CGImage? {
        let wide = size.width, high = size.height, half = wide / 2
        guard wide > 0, high > 0 else { return nil }
        // Each half has only two kinds of rows, in turn.
        func row(_ y: Int, above isAbove: Bool) -> Data {
            Data((0..<wide).map { x -> UInt8 in
                let odd = x < half ? (isAbove ? x & 1 : (x + y) & 1) : (isAbove ? y & 1 : (x / 2) & 1)
                return odd == 1 ? 200 : 0
            })
        }
        let above = [row(0, above: true), row(1, above: true)], below = [row(0, above: false), row(1, above: false)]
        var all = Data(capacity: wide * high)
        for y in 0..<high { all.append(y < high / 2 ? above[y & 1] : below[y & 1]) }
        guard let provider = CGDataProvider(data: all as CFData) else { return nil }
        return CGImage(width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
