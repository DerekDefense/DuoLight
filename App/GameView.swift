import AVFoundation
import DuoCore
import Metal
import os
import QuartzCore
import simd
import SwiftUI

/// What the picture is compared with, across a line on the screen.
enum Comparison: Equatable {
    /// Imitated from the same frame, so both sides show the same moment.
    case halfColour, ordinaryRange
    /// The frame that was on the screen before the last change.
    case before
}

/// The figures as a small picture, which becomes part of the game's own. Anything that lies over the game as a view makes the system put the
/// whole screen together anew for every frame, on the graphics chip that also draws the game and, with PyroWave, decodes it. At 120 fps
/// there is no time for that, and then the figures halve what they measure.
final class Plate: Equatable, @unchecked Sendable {
    let texture: MTLTexture
    /// In the screen's own pixels.
    let frame: CGRect
    init(_ texture: MTLTexture, frame: CGRect) { self.texture = texture; self.frame = frame }
    static func == (a: Plate, b: Plate) -> Bool { a === b }

    /// Takes a picture with sRGB's values, as views are drawn.
    convenience init?(_ image: CGImage, at corner: CGPoint) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = .shaderRead; d.storageMode = .shared
        guard let bytes = context.data, let texture = GPU.device.makeTexture(descriptor: d) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        self.init(texture, frame: CGRect(origin: corner, size: CGSize(width: width, height: height)))
    }
}

private struct PlatePlace { var frame = SIMD4<Float>(), how = SIMD4<Float>() }

/// How the game is drawn. The interface writes it, the drawing thread reads it.
final class Drawing: @unchecked Sendable {
    struct State: Equatable {
        var glow: Float = 1, vividness: Float = 1, shadows: Float = 0, sharpen: Float = 0
        var crisp = false, fill = false
        var comparison: Comparison?
        /// Where the line is, 0 to 1 across the game.
        var line: Float = 0.5
        /// Magnification and the middle of what is shown, for looking closer.
        var zoom: Float = 1, centre = SIMD2<Float>(0.5, 0.5)
        /// The part the lens shows.
        var lens = SIMD4<Float>(0.7, 0.05, 0.25, 0.25)
        /// The brightest that this picture gets, in nits.
        var brightest: Float = 1000
        /// *HDR brightness*, 0 for *Automatic*, and what that is on this screen.
        var wished: Float = 0, own: Float = 1000
        /// HDR goes to the screen as it is, whatever room the system says there is above white.
        var forceHDR = false
        /// *Timing: Quick*.
        var quick = false
        /// *Way to the display*. `direct` is `StraightWay`'s, which has nothing drawn here.
        var output = "plain"
        /// *Correction strength*, where the way is the corrected one.
        var correction = 3
        /// The figures, if they are to be seen.
        var plate: Plate?
    }
    private let lock = NSLock()
    private var state = State()
    var now: State { get { lock.withLock { state } } set { lock.withLock { state = newValue } } }

    func lay(_ plate: Plate) { lock.withLock { state.plate = plate } }
    /// Takes away this one only. When the figures move to another screen, the new ones can be there before the old ones go.
    func lift(_ plate: Plate?) { lock.withLock { if let plate, state.plate == plate { state.plate = nil } } }

    func use(_ setup: Setup, own: Int) {
        lock.withLock {
            state.wished = Float(setup.number(.peak)); state.own = Float(own)
            state.glow = Float(setup.number(.glow) / 100)
            state.vividness = Float(setup.number(.vividness) / 100)
            state.shadows = Float(setup.number(.shadows) / 100)
            state.sharpen = Float(setup.number(.sharpen) / 100)
            state.crisp = setup.choice(.upscale) == "crisp"
            state.fill = setup.choice(.fit) == "fill"
            state.forceHDR = setup.flag(.forceHDR)
            state.quick = setup.choice(.pacing) == "quick"
            state.output = Staging.words.contains("half") ? "half" : setup.choice(.output)
            state.correction = Int(setup.number(.correction))
        }
    }
}

struct Look {
    var fromY = SIMD4<Float>(), fromCb = SIMD4<Float>(), fromCr = SIMD4<Float>()
    var levels = SIMD4<Float>(), area = SIMD4<Float>(0, 0, 1, 1), taste = SIMD4<Float>(), luma = SIMD4<Float>(), flags = SIMD4<Float>(), result = SIMD4<Float>()
}

/// Draws one view of the game: the game itself, or the lens on a part of it.
final class Painter: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    enum Role { case game, lens }

    private static let queue = GPU.device.makeCommandQueue()!
    private static let measuring = GPU.device.makeCommandQueue()!
    /// Twice the memory of the other, so only for HDR.
    private static let deep = MTLPixelFormat.rgba16Float
    private static let pipeline = made(for: .bgr10a2Unorm), deepPipeline = made(for: deep)
    private static let platePipeline = made(for: .bgr10a2Unorm, isPlate: true), deepPlatePipeline = made(for: deep, isPlate: true)
    private static func made(for formats: MTLPixelFormat..., isPlate: Bool = false, isVideo: Bool = false) -> MTLRenderPipelineState {
        let library = GPU.device.makeDefaultLibrary()!, d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: isPlate ? "platePlace" : "cover")
        d.fragmentFunction = library.makeFunction(name: (isPlate ? "plate" : "paint") + (isVideo ? "Video" : ""))
        for (i, format) in formats.enumerated() where format != .invalid {
            let target = d.colorAttachments[i]!
            target.pixelFormat = format
            guard isPlate else { continue }
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one; target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.writeMask = [.red, .green, .blue]
        }
        return try! GPU.device.makeRenderPipelineState(descriptor: d)
    }
    /// What draws the game, and the figures over it, for one kind of target.
    private struct Brushes {
        let game: MTLRenderPipelineState, plate: MTLRenderPipelineState
        init(_ game: MTLRenderPipelineState, _ plate: MTLRenderPipelineState) { self.game = game; self.plate = plate }
        /// For a video's planes: brightness, colour, or both at once where they have the same size.
        init(light: Bool, colour: Bool) {
            let light = light ? MTLPixelFormat.r16Unorm : .invalid, colour = colour ? MTLPixelFormat.rg16Unorm : .invalid
            self.init(Painter.made(for: light, colour, isVideo: true), Painter.made(for: light, colour, isPlate: true, isVideo: true))
        }
    }
    private static let ordinary = Brushes(pipeline, platePipeline), bright = Brushes(deepPipeline, deepPlatePipeline)
    private static let bothPlanes = Brushes(light: true, colour: true), lightPlane = Brushes(light: true, colour: false), colourPlane = Brushes(light: false, colour: true)
    /// One thread draws everything, away from the interface, so a busy menu can't make the game stutter.
    private static let loop: RunLoop = {
        final class Box: @unchecked Sendable { var loop: RunLoop! }
        let ready = DispatchSemaphore(value: 0), box = Box()
        let thread = Thread {
            box.loop = RunLoop.current
            RunLoop.current.add(Port(), forMode: .default)
            ready.signal()
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = "Game drawing"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return box.loop
    }()

    private let layer: CAMetalLayer, role: Role, pictures: PictureQueue, drawing: Drawing
    private var link: CAMetalDisplayLink?, quickLink: CADisplayLink?

    /// How the pictures get to the screen: with a place two refreshes ahead, with none, or as a video's, with full colour or not.
    private enum Route: Equatable {
        case even, quick, video(full: Bool)
        var isVideo: Bool { if case .video = self { true } else { false } }
    }
    /// The one in use: on the thread that draws, and where it is started and stopped.
    private var route = Route.even, started: Route?
    /// Whether the system was asked to set the display up for the game alone: as above, in both places. See `Takeover`.
    private var isOwn = false, startedOwn = false
    /// Whether the system's shrinking is to be made up for: as above. See `Corrected`.
    private var isCorrected = false, startedCorrected = false
    /// The display's pixels, and the points that the system draws for those.
    @MainActor private var sizes = (shown: CGSize.zero, drawn: CGSize.zero)
    private let corrected = OSAllocatedUnfairLock<Corrected?>(initialState: nil)
    @MainActor private lazy var takeover = Takeover()
    /// Only on a connected display, and until it turns out not to work there.
    private let video = OSAllocatedUnfairLock<VideoWay?>(initialState: nil)
    /// Where a canvas comes from.
    private enum Canvas { case drawable(CAMetalDrawable), video(VideoWay.Canvas, VideoWay) }
    private weak var screen: UIScreen?
    private let lead = OSAllocatedUnfairLock(initialState: Lead())
    /// The room above ordinary white: what the screen says, and what the pictures are fitted into. See `Highlights`.
    private let screenRoom = OSAllocatedUnfairLock(initialState: 1.0)
    private var asking: Task<Void, Never>?, highlights = Highlights(), lastDrawn = 0.0
    private var cache: CVMetalTextureCache?
    private var layerTakes: Result?
    private var lastState: Drawing.State?, lastPicture: Picture?, lastSize = CGSize.zero
    private(set) var hertz = 120.0
    private let latch = OSAllocatedUnfairLock(initialState: Latch())
    /// All of them draw on one thread, so none may wait there while another has something to draw.
    private static let running = OSAllocatedUnfairLock(initialState: 0)

    init(layer: CAMetalLayer, role: Role, pictures: PictureQueue, drawing: Drawing) {
        self.layer = layer; self.role = role; self.pictures = pictures; self.drawing = drawing
        super.init()
        layer.device = GPU.device
        layer.pixelFormat = .bgr10a2Unorm
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
        layer.isOpaque = true
        CVMetalTextureCacheCreate(nil, nil, GPU.device, nil, &cache)
    }

    private func wanted(_ state: Drawing.State) -> Route {
        guard role == .game else { return .even }
        if state.output == "video" || state.output == "half", video.withLock({ $0 != nil }) { return .video(full: state.output != "half") }
        return state.quick ? .quick : .even
    }

    private func wantsOwn(_ state: Drawing.State) -> Bool { role == .game && state.output == "own" }

    private func wantsCorrected(_ state: Drawing.State) -> Bool { role == .game && state.output == "corrected" }

    @MainActor func fit(shown: CGSize, drawn: CGSize) {
        guard sizes.shown != shown || sizes.drawn != drawn else { return }
        sizes = (shown, drawn)
        fitLayer(corrected: startedCorrected)
    }

    /// Gives the layer the display's own pixels, or as many points as the system shrinks to those. What each picture then needs, its size says.
    @MainActor private func fitLayer(corrected wish: Bool) {
        var size = sizes.shown
        guard size.width > 0, size.height > 0 else { return }
        if wish {
            let (shown, drawn) = sizes
            let one = corrected.withLock { there -> Corrected? in
                if there?.shown != shown || there?.drawn != drawn { there = Corrected(shown: shown, drawn: drawn) }
                return there
            }
            if one != nil { size = drawn }
            Log.shared.add("Corrected: \(one == nil ? "not possible here, standard instead" : "drawn for the shrinking"), \(Int(drawn.width)) x \(Int(drawn.height)) points for \(Int(shown.width)) x \(Int(shown.height)) pixels")
        }
        if layer.drawableSize != size { layer.drawableSize = size }
    }

    /// Makes the way for videos ready, and gives its layer, which belongs over the other.
    @MainActor func openVideo() -> CALayer {
        if let there = video.withLock({ $0 }) { return there.layer }
        let way = VideoWay()
        way.failed = { [weak self] in
            Log.shared.add("Video: given up. The picture goes the standard way from here on")
            self?.video.withLock { $0 = nil }
        }
        video.withLock { $0 = way }
        videoLayer = way.layer
        return way.layer
    }
    private weak var videoLayer: CALayer?

    @MainActor func start(hertz: Int, on screen: UIScreen) {
        stop()
        let route = wanted(drawing.now), own = wantsOwn(drawing.now), before = started, beforeOwn = startedOwn, corrected = wantsCorrected(drawing.now), beforeCorrected = startedCorrected
        started = route; startedOwn = own; startedCorrected = corrected
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if corrected != beforeCorrected { fitLayer(corrected: corrected) }
        layer.isHidden = route.isVideo; videoLayer?.isHidden = !route.isVideo
        CATransaction.commit()
        if before?.isVideo == true, !route.isVideo { video.withLock { $0 }?.end() }
        if before != route || beforeOwn != own || beforeCorrected != corrected, videoLayer != nil { Log.shared.add("Way to the display: \(own ? "its own" : route == .video(full: true) ? "video, 4:4:4" : route.isVideo ? "video, 4:2:0" : corrected ? "corrected" : "standard")") }
        self.hertz = Double(hertz); self.screen = screen
        if own, screen != UIScreen.main { takeover.begin(layer, on: screen) } else { takeover.end() }
        // The room changes with the screen's brightness, and nothing tells when.
        asking = Task { [weak self, weak screen] in
            while !Task.isCancelled, let self, let screen {
                // A little more than none, where the screen can: were nothing ever brighter than white, it might not make room at all.
                let room = max(Double(screen.currentEDRHeadroom), min(Double(screen.potentialEDRHeadroom), 1.3))
                self.screenRoom.withLock { $0 = room }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        Self.running.withLock { $0 += 1 }
        let range = CAFrameRateRange(minimum: Float(min(hertz, 80)), maximum: Float(hertz), preferred: Float(hertz))
        if route != .even {
            let quick = screen.displayLink(withTarget: self, selector: #selector(refresh)) ?? CADisplayLink(target: self, selector: #selector(refresh))
            // This one only tells of each refresh. Where to draw is asked for here, and what was drawn is shown as soon as the screen takes
            // it, where the other has a place for each picture two refreshes ahead.
            quick.preferredFrameRateRange = range
            quickLink = quick
            lead.withLock { $0 = Lead() }
            begin(route, own: own, corrected: corrected) { quick.add(to: Self.loop, forMode: .default) }
            return
        }
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
        // One refresh is the least that can be asked for. The system adds what it needs itself.
        link.preferredFrameLatency = 1
        link.preferredFrameRateRange = range
        self.link = link
        begin(.even, own: own, corrected: corrected) { link.add(to: Self.loop, forMode: .default) }
    }

    /// The one before was ended on the same thread, so by now it has let go of the layer.
    private func begin(_ route: Route, own: Bool, corrected: Bool, _ add: @escaping () -> Void) {
        Self.loop.perform {
            // Made now, so that the figures don't cost a frame when they first appear.
            _ = Self.ordinary; _ = Self.bright
            if route == .video(full: true) { _ = Self.bothPlanes } else if route.isVideo { _ = Self.lightPlane; _ = Self.colourPlane }
            if corrected { Corrected.prepare() }
            // Another layer hasn't had the present picture yet.
            if self.route != route { self.lastPicture = nil }
            self.route = route; self.isOwn = own; self.isCorrected = corrected
            self.latch.withLock { $0 = Latch() }
            add()
        }
        CFRunLoopWakeUp(Self.loop.getCFRunLoop())
    }

    @MainActor func stop() {
        asking?.cancel(); asking = nil
        guard link != nil || quickLink != nil else { return }
        let old = link, oldQuick = quickLink
        link = nil; quickLink = nil
        Self.running.withLock { $0 -= 1 }
        old?.isPaused = true; oldQuick?.isPaused = true
        Self.loop.perform { old?.invalidate(); oldQuick?.invalidate() }
        CFRunLoopWakeUp(Self.loop.getCFRunLoop())
    }

    /// The display goes back to how the system had it.
    @MainActor func giveBack() { takeover.end() }

    /// *Timing* or *Way to the display* was changed.
    private func change() {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.link != nil || self.quickLink != nil, let screen = self.screen,
                      self.started != self.wanted(self.drawing.now) || self.startedOwn != self.wantsOwn(self.drawing.now) || self.startedCorrected != self.wantsCorrected(self.drawing.now) else { return }
                self.start(hertz: Int(self.hertz), on: screen)
            }
        }
    }

    /// A refresh has just begun. What is drawn before the next one can be shown then, if the system doesn't need longer.
    @objc private func refresh(_ link: CADisplayLink) {
        let asked = CACurrentMediaTime(), length = max(link.targetTimestamp - link.timestamp, 0.5 / hertz)
        if case .video(let full) = route {
            // The video layer shows a picture with the first refresh after it was handed over.
            guard let way = video.withLock({ $0 }) else { change(); return }
            let size = layer.drawableSize
            guard size.width >= 2, size.height >= 2 else { return }
            autoreleasepool {
                paint(at: link.targetTimestamp, by: link.targetTimestamp, asked: asked, pause: 0, size: size) { hdr in way.canvas(size, full: full, hdr: hdr).map { .video($0, way) } }
            }
            return
        }
        let (skips, refreshes) = lead.withLock { ($0.skips(now: asked), $0.refreshes) }
        if skips { return }
        let left = (link.targetTimestamp - asked) * 1_000_000, alone = Self.running.withLock { $0 } == 1
        var pause = latch.withLock { alone ? $0.wait(left: min(left, length * 1_000_000)) : 0 }
        if pause > 100 { Self.sleep(until: asked + pause / 1_000_000) } else { pause = 0 }
        // The layer has only a few to draw on, and gets each back once nobody holds it any more.
        autoreleasepool {
            paint(at: link.timestamp + Double(refreshes) * length, by: link.targetTimestamp, asked: asked, pause: pause, since: link.timestamp, length: length, size: layer.drawableSize) { _ in self.layer.nextDrawable().map { .drawable($0) } }
        }
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let asked = CACurrentMediaTime()
        var pause = 0.0
        if role == .game {
            let alone = Self.running.withLock { $0 } == 1, left = (update.targetTimestamp - asked) * 1_000_000, refresh = 1_000_000 / hertz
            pause = latch.withLock { alone ? $0.wait(left: min(left, refresh)) : 0 }
            if pause > 100 { Self.sleep(until: asked + pause / 1_000_000) } else { pause = 0 }
        }
        paint(at: update.targetPresentationTimestamp, by: update.targetTimestamp, asked: asked, pause: pause,
              size: CGSize(width: update.drawable.texture.width, height: update.drawable.texture.height)) { _ in .drawable(update.drawable) }
    }

    /// Draws the picture that is due when the screen shows it `at`, which has to be done `by` then. `since`: when the refresh began, and its
    /// `length`, where nothing says for sure when the screen will show it.
    private func paint(at presentation: CFTimeInterval, by deadline: CFTimeInterval, asked: CFTimeInterval, pause: Double, since: CFTimeInterval? = nil, length: Double = 0, size full: CGSize,
                       on next: (_ hdr: Bool) -> Canvas?) {
        let state = drawing.now, ahead = max(0, presentation - asked) * 1_000_000
        // The layer's own size says whether there is something to make up for, as a new one only counts from a later drawable on.
        let corrected = role == .game && !route.isVideo ? self.corrected.withLock { $0?.drawn == full ? $0 : nil } : nil, size = corrected?.shown ?? full
        if role == .game {
            if wanted(state) != route || wantsOwn(state) != isOwn || wantsCorrected(state) != isCorrected { change() }
            if !route.isVideo, let news = latch.withLock({ $0.asked(ahead: ahead, refresh: 1_000_000 / hertz) }) {
                Log.shared.add(String(format: route == .quick ? "Quick: the screen shows a picture %.1f refreshes after it was asked for, drawn within %.1f ms. Room above white: %.1f"
                    : "The system asks for a picture %.1f refreshes before it shows it, and wants it drawn within %.1f ms. Room above white: %.1f", news, (deadline - asked) * 1000, highlights.room ?? 0))
            }
        }
        let chosen = CACurrentMediaTime(), notice = max(0, presentation - chosen) * 1_000_000
        let target = GameStream.now &+ UInt64(notice)
        let fresh = role == .game ? pictures.next(at: target, notice: notice, refresh: 1_000_000 / hertz) : nil
        guard let picture = fresh ?? pictures.latest else { return }
        let earlier = role == .game && state.comparison == .before ? pictures.before : nil
        let bright = picture.facts.hdr || earlier?.facts.hdr == true
        let isOther = bright && highlights.follow(screenRoom.withLock { $0 }, after: chosen - lastDrawn)
        // Nothing new to see: leave the screen as it is, and the battery alone.
        if picture === lastPicture, state == lastState, full == lastSize, !isOther { return }
        guard let target = next(bright) else { if fresh != nil { pictures.figures?.dropped(at: GameStream.now) }; return }
        lastPicture = picture; lastState = state; lastSize = full; lastDrawn = chosen

        guard let commands = Self.queue.makeCommandBuffer() else { return }
        var held: [Any] = [picture]
        /// Draws everything once, on targets of the screen's size times `scale`.
        typealias Plane = (texture: MTLTexture, empty: MTLClearColor)
        func draw(on targets: [Plane?], with brushes: Brushes, as result: Result, scale: CGFloat = 1) {
            let pass = MTLRenderPassDescriptor()
            for (i, target) in targets.enumerated() {
                guard let target else { continue }
                pass.colorAttachments[i].texture = target.texture
                pass.colorAttachments[i].loadAction = .clear
                pass.colorAttachments[i].storeAction = .store
                pass.colorAttachments[i].clearColor = target.empty
            }
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.setRenderPipelineState(brushes.game)
            if result == .filmPQ || result == .film { var colours = VideoColours(wide: bright); encoder.setFragmentBytes(&colours, length: MemoryLayout<VideoColours>.stride, index: 1) }
            let whole = CGSize(width: (size.width * scale).rounded(.down), height: (size.height * scale).rounded(.down))
            func frame(_ picture: Picture) -> CGRect {
                // The lens fills its window; which part it shows already has the window's shape.
                let frame = role == .lens ? CGRect(origin: .zero, size: size) : Self.frame(of: picture, in: size, fill: state.fill)
                return frame.applying(CGAffineTransform(scaleX: scale, y: scale))
            }
            if role == .game, let comparison = state.comparison {
                let here = frame(picture), cut = Int((here.minX + here.width * CGFloat(state.line)).rounded()).clamped(to: 0...Int(whole.width))
                var other = picture, imitate: Float = 0
                switch comparison {
                case .halfColour: imitate = 1
                case .ordinaryRange: imitate = 2
                case .before: other = earlier ?? picture
                }
                held.append(other)
                if cut > 0 {
                    encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: cut, height: Int(whole.height)))
                    held += self.draw(other, encoder, frame(other), state, as: result, imitate: imitate)
                }
                if cut < Int(whole.width) {
                    encoder.setScissorRect(MTLScissorRect(x: cut, y: 0, width: Int(whole.width) - cut, height: Int(whole.height)))
                    held += self.draw(picture, encoder, here, state, as: result, imitate: 0)
                }
            } else {
                held += self.draw(picture, encoder, frame(picture), state, as: result, imitate: 0)
                if role == .game, let plate = state.plate { lay(plate, encoder, on: size, scale: scale, with: brushes, as: result); held.append(plate) }
            }
            encoder.endEncoding()
        }

        switch target {
        case .drawable(let drawable):
            let canvas = drawable.texture
            if let corrected {
                // While the layer's size changes it can still give one of the size before.
                guard canvas.width == Int(full.width), canvas.height == Int(full.height), let own = corrected.canvas(deep: bright) else { lastPicture = nil; if fresh != nil { pictures.figures?.dropped(at: GameStream.now) }; return }
                let takes = prepareLayer(hdr: bright, for: canvas.pixelFormat)
                draw(on: [(own, MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1))], with: bright ? Self.bright : Self.ordinary, as: bright ? .numbers : .ordinary)
                corrected.draw(onto: canvas, takes: takes.number, strength: state.correction, commands)
                commands.addCompletedHandler { done in corrected.count(done.gpuEndTime - done.gpuStartTime, late: done.gpuEndTime > deadline, strength: state.correction, hdr: bright) }
                break
            }
            draw(on: [(canvas, MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1))], with: canvas.pixelFormat == Self.deep ? Self.bright : Self.ordinary, as: prepareLayer(hdr: bright, for: canvas.pixelFormat))
        case .video(let canvas, _):
            let black = VideoColours(wide: bright), result: Result = bright ? .filmPQ : .film
            let light: Plane = (canvas.light, MTLClearColor(red: Double(black.brightness.w), green: 0, blue: 0, alpha: 1))
            let colour: Plane = (canvas.colour, MTLClearColor(red: Double(black.blue.w), green: Double(black.red.w), blue: 0, alpha: 1))
            if canvas.colour.width == canvas.light.width { draw(on: [light, colour], with: Self.bothPlanes, as: result) }
            else { draw(on: [light], with: Self.lightPlane, as: result); draw(on: [nil, colour], with: Self.colourPlane, as: result, scale: 0.5) }
        }

        if case .video(let canvas, let way) = target {
            let figures = fresh != nil ? pictures.figures : nil
            // It may only be handed over once it is drawn: nothing says that the display's side waits for that.
            commands.addCompletedHandler { done in
                withExtendedLifetime(held) {}
                let late = done.gpuEndTime > deadline
                figures?.drew(at: GameStream.now, took: (done.gpuEndTime - chosen) * 1000, waited: max(0, done.gpuStartTime - chosen) * 1000)
                way.show(canvas) { taken in
                    guard taken else { figures?.dropped(at: GameStream.now); return }
                    // The system doesn't say when it was seen. The next refresh is the soonest.
                    let at = GameStream.now &+ UInt64(max(0, presentation - CACurrentMediaTime()) * 1_000_000)
                    figures?.shown(at: at, decode: picture.decode, wait: Double(Int64(at) - Int64(picture.ready)) / 1000, late: late, ahead: ahead / 1000)
                }
            }
            commands.commit()
            if fresh != nil, picture.facts.hdr, picture.facts.bits > 8, pictures.takeMeasure() { measure(picture) }
            return
        }
        guard case .drawable(let drawable) = target else { return }

        if fresh != nil {
            let figures = pictures.figures
            #if targetEnvironment(simulator)
            figures?.shown(at: GameStream.now, decode: picture.decode, wait: Double(Int64(GameStream.now) - Int64(picture.ready)) / 1000)   // it can't tell when
            #else
            let latest = presentation + 0.5 / hertz, latch = self.latch, lead = self.lead
            commands.addCompletedHandler { done in
                let took = (done.gpuEndTime - chosen) * 1_000_000, late = done.gpuEndTime > deadline
                latch.withLock { $0.drew(in: took); if late, since == nil { $0.missed(after: pause) } }
                figures?.drew(at: GameStream.now, took: took / 1000, waited: max(0, done.gpuStartTime - chosen) * 1000)
            }
            drawable.addPresentedHandler { drawable in
                guard drawable.presentedTime > 0 else { figures?.dropped(at: GameStream.now); return }
                // Without a place of its own, only this shows whether it was in time.
                if let since, lead.withLock({ $0.shown(after: drawable.presentedTime - since, refresh: length) }) { latch.withLock { $0.missed(after: pause) } }
                let ago = CACurrentMediaTime() - drawable.presentedTime
                let at = GameStream.now &- UInt64(max(0, ago) * 1_000_000)
                figures?.shown(at: at, decode: picture.decode, wait: Double(Int64(at) - Int64(picture.ready)) / 1000, late: drawable.presentedTime > latest,
                               ahead: ahead / 1000, pause: pause / 1000, after: (drawable.presentedTime - asked) * 1000)
            }
            #endif
        }
        commands.addCompletedHandler { _ in withExtendedLifetime(held) {} }
        commands.present(drawable)
        commands.commit()
        if fresh != nil, picture.facts.hdr, picture.facts.bits > 8, pictures.takeMeasure() { measure(picture) }
    }

    /// Notes how much of a picture is how dark, as it came. Beside the drawing, which doesn't wait for it.
    private func measure(_ picture: Picture) {
        guard let (textures, held) = textures(of: picture), textures[0].pixelFormat == .r16Unorm else { return }
        let width = textures[0].width, height = textures[0].height, row = width * 2
        guard let copy = GPU.device.makeBuffer(length: row * height, options: .storageModeShared), let commands = Self.measuring.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { return }
        blit.copy(from: textures[0], sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: copy, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * height)
        blit.endEncoding()
        // Apple keeps ten bits at the top of sixteen. PyroWave's values fill all sixteen.
        let isBuffer = if case .buffer = picture.planes { true } else { false }
        let full: Float = isBuffer ? 65472 : 65535, fullRange = picture.fullRange
        commands.addCompletedHandler { done in
            withExtendedLifetime((picture, held)) {}
            guard done.status == .completed else { return }
            DispatchQueue.global(qos: .utility).async {
                var shades = Shades(fullRange: fullRange)
                let values = copy.contents().bindMemory(to: UInt16.self, capacity: width * height)
                for y in stride(from: 0, to: height, by: 3) { for x in stride(from: 0, to: width, by: 3) { shades.add(Int((Float(values[y * width + x]) / full * 1023).rounded())) } }
                Log.shared.add("Light in the picture, as it came: \(shades.words)")
            }
        }
        commands.commit()
    }

    private static let ticks: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return 1_000_000_000 * Double(base.denom) / Double(base.numer)
    }()
    /// `CACurrentMediaTime` is the same clock in seconds.
    private static func sleep(until time: CFTimeInterval) { mach_wait_until(UInt64(time * ticks)) }

    /// What the layer is given. The shader knows them by these numbers.
    /// The last two are a video's, with and without HDR.
    private enum Result {
        /// `numbers` is for `Corrected`, which then gives the layer what it takes.
        case ordinary, pq, light, filmPQ, film, numbers
        var isBright: Bool { self != .ordinary && self != .film }
        var number: Float { switch self { case .ordinary, .film: 0; case .pq: 1; case .light: 2; case .filmPQ: 3; case .numbers: 4 } }
    }

    /// HDR is given as light, where 1 is ordinary white by definition. In PQ, the format it arrives in, Core Animation takes 100 nits for ordinary
    /// white, and HDR pictures count on 203 (ITU-R BT.2408). Handed on as it is, everything would be twice as bright as it was made.
    /// A new format only counts from the next drawable on, so what this one has decides.
    private func prepareLayer(hdr: Bool, for format: MTLPixelFormat) -> Result {
        let wanted = hdr ? Self.deep : .bgr10a2Unorm
        if layer.pixelFormat != wanted { layer.pixelFormat = wanted }
        let result: Result = !hdr ? .ordinary : format == Self.deep ? .light : .pq
        guard result != layerTakes else { return result }
        layerTakes = result
        // The system isn't told how bright the picture gets (`edrMetadata`). It would fit it to the screen in a pass of its own, and a game that
        // needs one never goes straight to the screen. The shader does that: see `Highlights`.
        switch result {
        case .ordinary, .film:
            // The PC's desktop is drawn for an ordinary (sRGB) screen.
            layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        case .light, .numbers:
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)
        case .pq, .filmPQ:
            layer.colorspace = CGColorSpace(name: CGColorSpace.itur_2100_PQ)
        }
        layer.wantsExtendedDynamicRangeContent = hdr
        return result
    }

    static func frame(of picture: Picture, in size: CGSize, fill: Bool) -> CGRect {
        let width = CGFloat(picture.facts.width), height = CGFloat(picture.facts.height)
        guard width > 0, height > 0 else { return CGRect(origin: .zero, size: size) }
        let across = size.width / width, down = size.height / height
        var scale = fill ? max(across, down) : min(across, down)
        // A hair of difference in shape isn't worth bars, or losing the exact match of pixels.
        if !fill, max(across, down) / scale < 1.02, abs(scale - 1) < 0.02 { scale = 1 }
        let w = (width * scale).rounded(), h = (height * scale).rounded()
        return CGRect(x: ((size.width - w) / 2).rounded(), y: ((size.height - h) / 2).rounded(), width: w, height: h)
    }

    private func draw(_ picture: Picture, _ encoder: MTLRenderCommandEncoder, _ frame: CGRect, _ state: Drawing.State, as result: Result, imitate: Float) -> [Any] {
        guard let (textures, held) = textures(of: picture) else { return [] }
        var look = Self.colours(picture)
        look.luma = SIMD4(Float(textures[0].width), Float(textures[0].height), Float(textures[1].width), Float(textures[1].height))
        look.levels.w = result.isBright && !picture.facts.hdr ? 1 : 0
        look.result.x = result.number
        // Where HDR is forced, the system believes that there is no room at all.
        if result.isBright, let to = Highlights.bounds(made: Double(state.brightest), wished: Double(state.wished), own: Double(state.own), room: highlights.room, trusts: !state.forceHDR) {
            look.result.y = Float(to.peak) * max(1, state.glow); look.result.z = Float(to.room)
        }
        look.taste = SIMD4(state.glow, state.vividness, state.shadows, state.sharpen)
        let separate: Float = textures.count == 3 ? 1 : 0
        let enlarged = role == .lens || state.zoom > 1 || frame.width > CGFloat(textures[0].width) * 1.01
        look.flags = SIMD4(separate, picture.facts.hdr ? 1 : 0, state.crisp && enlarged ? 1 : 0, imitate)
        if role == .lens { look.area = state.lens }
        else if state.zoom > 1 {
            let part = 1 / state.zoom, corner = simd_clamp(state.centre - part / 2, SIMD2(0, 0), SIMD2(1 - part, 1 - part))
            look.area = SIMD4(corner.x, corner.y, part, part)
        }
        encoder.setViewport(MTLViewport(originX: frame.minX, originY: frame.minY, width: frame.width, height: frame.height, znear: 0, zfar: 1))
        encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
        for i in 0..<3 { encoder.setFragmentTexture(textures[min(i, textures.count - 1)], index: i) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return held
    }

    private func lay(_ plate: Plate, _ encoder: MTLRenderCommandEncoder, on size: CGSize, scale: CGFloat, with brushes: Brushes, as result: Result) {
        var place = PlatePlace()
        place.frame = SIMD4(Float(plate.frame.minX / size.width), Float(plate.frame.minY / size.height), Float(plate.frame.width / size.width), Float(plate.frame.height / size.height))
        place.how.x = result.number
        encoder.setRenderPipelineState(brushes.plate)
        encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: size.width * scale, height: size.height * scale, znear: 0, zfar: 1))
        encoder.setVertexBytes(&place, length: MemoryLayout<PlatePlace>.stride, index: 0)
        encoder.setFragmentBytes(&place, length: MemoryLayout<PlatePlace>.stride, index: 0)
        encoder.setFragmentTexture(plate.texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func textures(of picture: Picture) -> ([MTLTexture], [Any])? {
        switch picture.planes {
        case .separate(let set): return (set.textures, [set])
        case .buffer(let buffer):
            guard let cache else { return nil }
            let deep = picture.facts.bits > 8
            var textures: [MTLTexture] = [], held: [Any] = []
            for plane in 0..<2 {
                var texture: CVMetalTexture?
                let format: MTLPixelFormat = plane == 0 ? (deep ? .r16Unorm : .r8Unorm) : (deep ? .rg16Unorm : .rg8Unorm)
                CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, format, CVPixelBufferGetWidthOfPlane(buffer, plane), CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &texture)
                guard let texture, let metal = CVMetalTextureGetTexture(texture) else { return nil }
                textures.append(metal); held.append(texture)
            }
            return (textures, held)
        }
    }

    static func colours(_ picture: Picture) -> Look {
        let wide = picture.facts.hdr, deep = picture.facts.bits > 8
        let red: Float = wide ? 0.2627 : 0.2126, blue: Float = wide ? 0.0593 : 0.0722, green = 1 - red - blue
        let top: Float = deep ? 1023 : 255, step: Float = deep ? 4 : 1
        let lightScale = picture.fullRange ? 1 : top / (219 * step), colourScale = picture.fullRange ? 1 : top / (224 * step)
        var look = Look()
        look.fromY = SIMD4(repeating: lightScale)
        look.fromCb = SIMD4(0, -2 * blue * (1 - blue) / green, 2 * (1 - blue), 0) * colourScale
        look.fromCr = SIMD4(2 * (1 - red), -2 * red * (1 - red) / green, 0, 0) * colourScale
        // Apple keeps ten bits at the top of sixteen.
        var stored: Float = 1
        if case .buffer = picture.planes, deep { stored = 65535 / 65472 }
        look.levels = SIMD4(stored, picture.fullRange ? 0 : 16 * step / top, 128 * step / top, 0)
        return look
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// The game, as a view.
final class GameSurface: UIView {
    private let inner = CAMetalLayer()
    private var videoLayer: CALayer?
    private let painter: Painter
    /// How many pixels the view has, which isn't always what the layer is drawn with.
    private var shown = CGSize.zero
    private let changed: ((GameSurface) -> Void)?
    private let role: Painter.Role
    /// What the log calls it.
    private let name: String
    private var looks: Task<Void, Never>?
    /// What was last seen of the screen beside its size.
    private var traits: ScreenTraits?
    /// How the device is folded, which can change the screen under the view.
    var fold: Model.Hinge? { didSet { if fold != oldValue { lookAgain() } } }

    init(role: Painter.Role, pictures: PictureQueue, drawing: Drawing, name: String, changed: ((GameSurface) -> Void)? = nil) {
        self.changed = changed
        self.name = name; self.role = role
        painter = Painter(layer: inner, role: role, pictures: pictures, drawing: drawing)
        super.init(frame: .zero)
        // A display that takes another mode doesn't always change its size in points.
        NotificationCenter.default.addObserver(self, selector: #selector(modeChanged), name: UIScreen.modeDidChangeNotification, object: nil)
        layer.addSublayer(inner)
        registerForTraitChanges([UITraitDisplayScale.self]) { (surface: GameSurface, _: UITraitCollection) in surface.lookAgain() }
        isUserInteractionEnabled = false
        backgroundColor = .black
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func modeChanged() { setNeedsLayout() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window?.windowScene != nil else { return }
        fit()
        changed?(self)
        lookAgain()
    }

    /// After a layout or a fold it is worked out a few times more, should the screen under the view not have settled yet. Nothing
    /// is changed unless the size is another, or the screen says something new of its speed or HDR. A big display is looked at for as
    /// long as it has the game, as it may say that late.
    private func lookAgain() {
        looks?.cancel()
        looks = Task { [weak self] in
            for pause in [0.1, 0.3, 0.6, 1, 2] {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled, let self else { return }
                if self.fit() { self.changed?(self) }
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, let screen = self.window?.windowScene?.screen, screen != UIScreen.main else { return }
                if self.fit() { self.changed?(self) }
            }
        }
    }

    /// Makes what is drawn on as large as the view is in the screen's pixels. True if that, the screen's speed or its HDR is another
    /// than before.
    @discardableResult private func fit() -> Bool {
        guard let screen = window?.windowScene?.screen else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inner.frame = bounds
        videoLayer?.frame = bounds
        // A connected display is drawn in its mode's own pixels, which its scale doesn't always come to.
        var scale = screen.nativeScale
        if screen != UIScreen.main, let mode = screen.currentMode?.size, screen.bounds.width > 0 { scale = mode.width / screen.bounds.width }
        let native = screen.nativeBounds.size, points = screen.bounds.size
        scale = Panel.scale(native: Size(Int(native.width), Int(native.height)), width: points.width, height: points.height, reported: scale)
        if inner.contentsScale != scale { inner.contentsScale = scale }
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let isNew = size.width > 0 && size.height > 0 && shown != size
        // What the system puts a display's picture together at, which it shrinks to the mode. Only for a view that is all there is on it.
        let isWhole = screen != UIScreen.main && abs(bounds.width - points.width) < 0.5 && abs(bounds.height - points.height) < 0.5
        painter.fit(shown: size, drawn: isWhole ? CGSize(width: (points.width * screen.scale).rounded(), height: (points.height * screen.scale).rounded()) : size)
        if isNew {
            shown = size
            Log.shared.add("Drawing, \(name): \(Int(bounds.width)) x \(Int(bounds.height)) points at \(String(format: "%.3f", scale)), \(Int(size.width)) x \(Int(size.height)) pixels. "
                + "Screen: bounds \(Int(points.width)) x \(Int(points.height)), native \(Int(native.width)) x \(Int(native.height)), scale \(String(format: "%.3f", screen.scale)), native scale \(String(format: "%.3f", screen.nativeScale))\(screen == UIScreen.main ? ", main" : "")")
        }
        CATransaction.commit()
        let now = ScreenTraits(hertz: screen.maximumFramesPerSecond, headroom: Double(screen.potentialEDRHeadroom))
        guard now != traits else { return isNew }
        if let traits, traits.hertz != now.hertz { painter.start(hertz: now.hertz, on: screen) }
        traits = now
        return true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.windowScene?.screen, videoLayer == nil, role == .game, screen != UIScreen.main || Staging.words.contains("video") {
            let way = painter.openVideo()
            way.frame = bounds
            layer.addSublayer(way)
            videoLayer = way
        }
        if let screen = window?.windowScene?.screen { painter.start(hertz: screen.maximumFramesPerSecond, on: screen) } else { painter.stop(); painter.giveBack() }
        setNeedsLayout()
    }

    /// The picture's size in the panel's own pixels.
    var pixels: Size { Size(Int(shown.width), Int(shown.height)) }
    var pixelsPerPoint: CGFloat { inner.contentsScale }
}

struct GameSurfaceView: UIViewRepresentable {
    var role = Painter.Role.game
    let pictures: PictureQueue, drawing: Drawing
    var name = "lens"
    var fold: Model.Hinge?
    var changed: ((GameSurface) -> Void)?
    func makeUIView(context: Context) -> GameSurface { GameSurface(role: role, pictures: pictures, drawing: drawing, name: name, changed: changed) }
    func updateUIView(_ view: GameSurface, context: Context) { view.fold = fold }
}
