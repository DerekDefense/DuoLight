import AVFoundation
import DuoCore
import Observation
import SwiftUI
import UIKit

/// Finds out how a connected display can get a picture with its own pixels. An iPad can put the picture for a display together larger than the
/// display and then shrink it. Where that isn't by a whole number, lines of one pixel get wavy. Only the device with that display can tell
/// - in which of the display's modes the system draws exactly,
/// - by which filter it shrinks (`Shrink`), so that a picture can be drawn to come out right,
/// - whether a film, which the system shows without a window of the app, is shrunk too.
@MainActor @Observable final class ModeTest {
    static let shared = ModeTest()

    enum Job { case modes, patches, film }

    struct Found: Identifiable {
        let id: Int
        let asked: Size
        let got: Size?
        let drawn: Size
        var wasTaken: Bool { got == asked }
        var isExact: Bool { got == drawn }
        var words: String {
            guard let got else { return "The display says nothing" }
            let how = isExact ? "exact" : String(format: "drawn at %@, %.2f times as wide", drawn.text, Double(drawn.width) / Double(max(got.width, 1)))
            return wasTaken ? how.prefix(1).uppercased() + how.dropFirst() : "Refused. The display is in \(got.text) instead, \(how)"
        }
    }

    private(set) var job: Job?
    var isRunning: Bool { job != nil }
    /// How many patches are on the display, and the one that was called the most even.
    private(set) var patches = 0
    var choice = 0 { didSet { if choice != oldValue, choice > 0 { Log.shared.add("Patches: the most even one is \(choice)") } } }
    /// The film, while it plays.
    private(set) var film: AVPlayer?
    /// Whether the display has the film to itself. Nil before it has begun.
    private(set) var filmIsAlone: Bool?
    private(set) var step = 0
    private(set) var steps = 0
    private(set) var found: [Found] = []
    private(set) var note: String?
    /// The display's scene can go and come again when its mode changes.
    @ObservationIgnored private weak var scene: UIWindowScene?
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var work: Task<Void, Never>?

    func start(_ what: Job) {
        guard !isRunning, Model.shared.player.phase == .idle else { return }
        job = what
        note = nil
        UIApplication.shared.isIdleTimerDisabled = true
        switch what {
        case .modes:
            step = 0; steps = 0; found = []
            Log.shared.add("Display modes: the test begins")
            work = Task { await goThroughModes() }
        case .patches:
            patches = 0; choice = 0
            Log.shared.add("Patches: the test begins")
            work = Task { await showPatches() }
        case .film:
            filmIsAlone = nil
            Log.shared.add("Film: the test begins")
            work = Task { await playFilm() }
        }
        // A film needs the display without a window of DuoLight on it.
        if what != .film { Front.wantDisplay(true) }
    }
    func stop() { work?.cancel() }

    func came(_ scene: UIWindowScene) { self.scene = scene }
    func went(_ scene: UIScene) { if self.scene === scene { self.scene = nil; window = nil } }

    private func goThroughModes() async {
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
        await giveBack(home)
    }

    private func giveBack(_ home: UIScreenMode?) async {
        window = nil
        if let screen = scene?.screen, let home { screen.currentMode = home }
        // In a task of its own, as this one may have been stopped and then waits for nothing.
        await Task { try? await Task.sleep(for: .seconds(1)) }.value
        UIApplication.shared.isIdleTimerDisabled = false
        job = nil
        Front.wantDisplay(false)
        if Model.shared.player.phase != .idle {      // a game has begun meanwhile, and wants the display with its own window
            try? await Task.sleep(for: .milliseconds(500))
            Front.wantDisplay(true)
        }
    }

    /// Lines of one pixel, drawn for each guess of how the system shrinks. They stay until they are stopped.
    private func showPatches() async {
        if let screen = await display(), let scene {
            try? await Task.sleep(for: .milliseconds(500))
            let window = UIWindow(windowScene: scene), page = PatchPage()
            window.rootViewController = page
            window.isHidden = false
            self.window = window
            // The system decides how large it draws once there is a window.
            try? await Task.sleep(for: .seconds(1.5))
            let drawn = Self.drawn(screen), shown = Self.now(screen) ?? drawn
            Log.shared.add("Patches: \(Self.words(screen)). Drawn at \(drawn.text)")
            let across = Shrink.period(drawn: drawn.width, shown: shown.width), down = Shrink.period(drawn: drawn.height, shown: shown.height)
            if Task.isCancelled {
            } else if drawn == shown {
                note = "iPadOS draws this display exactly now, so there is nothing to undo."
            } else if let across, let down, across == down {
                let all = await Task.detached(priority: .userInitiated) { Shrink.patches(points: across.points, pixels: across.pixels) }.value
                if !Task.isCancelled, self.window === window {
                    page.show(all, period: across.points, drawn: drawn, scale: screen.scale)
                    patches = all.count
                    Log.shared.add("Patches: " + all.map { "\($0.number) \($0.name)" }.joined(separator: "; "))
                    while !Task.isCancelled, self.window === window { try? await Task.sleep(for: .milliseconds(300)) }
                    if !Task.isCancelled { note = "The display went away." }
                }
            } else {
                note = "iPadOS draws this display in a way that this test doesn’t know."
            }
        } else if !Task.isCancelled { note = "The display didn’t come." }
        Log.shared.add("Patches: \(note ?? "ended")")
        await giveBack(nil)
    }

    /// Plays the same lines as a film, which the system may show on the display by itself, without a window of DuoLight.
    private func playFilm() async {
        if let url = Bundle.main.url(forResource: "lines", withExtension: "mp4") {
            let player = AVPlayer(url: url)
            player.isMuted = true
            player.allowsExternalPlayback = true
            player.usesExternalPlaybackWhileExternalScreenIsActive = true
            player.externalPlaybackVideoGravity = .resizeAspect
            player.preventsDisplaySleepDuringVideoPlayback = true
            film = player
            player.play()
            for second in 1...30 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { break }
                if player.currentItem?.status == .failed { note = "The film doesn’t play."; Log.shared.add("Film: \(player.currentItem?.error.map { "\($0)" } ?? "failed")"); break }
                let isAlone = player.isExternalPlaybackActive
                if filmIsAlone != isAlone { Log.shared.add("Film, second \(second): the display has it \(isAlone ? "to itself" : "only as a copy of this screen, or not at all")") }
                filmIsAlone = isAlone
            }
            Log.shared.add("Film: ended after \(String(format: "%.1f", player.currentTime().seconds)) s")
            player.pause()
            player.replaceCurrentItem(with: nil)
            film = nil
        }
        UIApplication.shared.isIdleTimerDisabled = false
        job = nil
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

/// Numbered squares of fine lines over the whole display, each point of them a point of what the system draws.
private final class PatchPage: UIViewController {
    override func loadView() { view = UIView(); view.backgroundColor = .black }

    func show(_ all: [Shrink.Patch], period: Int, drawn: Size, scale: CGFloat) {
        // In whole periods, so that the lines of each square meet the display's pixels in the same way.
        let wide = drawn.width / period, high = drawn.height / period, columns = 6, rows = (all.count + columns - 1) / columns
        let cell = (wide: wide / columns, high: high / rows), gap = max(1, cell.wide / 8), title = max(1, cell.high / 6)
        let side = min(cell.wide - gap, cell.high - title - 1)
        guard side > 0 else { return }
        let point = { (periods: Int) in CGFloat(periods * period) / scale }
        for (index, patch) in all.enumerated() {
            let x = index % columns * cell.wide + gap / 2, y = index / columns * cell.high
            let name = UILabel(frame: CGRect(x: point(x), y: point(y), width: point(side), height: point(title)))
            name.text = "\(patch.number)"
            name.textColor = .white
            name.textAlignment = .center
            name.font = .systemFont(ofSize: point(title) * 0.6, weight: .semibold)
            view.addSubview(name)
            guard let picture = Self.picture(patch.line, side: side * period) else { continue }
            let square = UIImageView(image: UIImage(cgImage: picture, scale: scale, orientation: .up))
            square.frame = CGRect(x: point(x), y: point(y + title), width: point(side), height: point(side))
            square.layer.magnificationFilter = .nearest
            square.layer.minificationFilter = .nearest
            view.addSubview(square)
        }
    }

    /// On the left lines that stand, on the right lines that lie.
    private static func picture(_ line: [UInt8], side: Int) -> CGImage? {
        guard !line.isEmpty, side > 0 else { return nil }
        let half = side / 2, standing = (0..<half).flatMap { at -> [UInt8] in let one = line[at % line.count]; return [one, one, one, 255] }
        var all = Data(capacity: side * side * 4)
        for y in 0..<side {
            let one = line[y % line.count]
            all.append(contentsOf: standing)
            for _ in half..<side { all.append(contentsOf: [one, one, one, 255]) }
        }
        guard let provider = CGDataProvider(data: all as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// The film on this device. While the display has it to itself, the system shows nothing here.
struct FilmView: UIViewRepresentable {
    let player: AVPlayer
    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        (view.layer as? AVPlayerLayer)?.player = player
        return view
    }
    func updateUIView(_ view: Screen, context: Context) { (view.layer as? AVPlayerLayer)?.player = player }
}
