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
    private static func made(for format: MTLPixelFormat, isPlate: Bool = false) -> MTLRenderPipelineState {
        let library = GPU.device.makeDefaultLibrary()!, d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: isPlate ? "platePlace" : "cover")
        d.fragmentFunction = library.makeFunction(name: isPlate ? "plate" : "paint")
        let target = d.colorAttachments[0]!
        target.pixelFormat = format
        if isPlate {
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one; target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.writeMask = [.red, .green, .blue]
        }
        return try! GPU.device.makeRenderPipelineState(descriptor: d)
    }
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
    /// Which of the two has the layer. Only used on the thread that draws.
    private var isQuick = false
    private weak var screen: UIScreen?
    private let lead = OSAllocatedUnfairLock(initialState: Lead())
    /// The room above ordinary white: what the screen says, and what the pictures are fitted into. See `Highlights`.
    private let screenSays = OSAllocatedUnfairLock(initialState: (room: 1.0, headroom: 1.0, isOwn: true))
    /// What ordinary white is given as, in a picture with HDR.
    private var white = 1.0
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

    @MainActor func start(hertz: Int, on screen: UIScreen) {
        stop()
        self.hertz = Double(hertz); self.screen = screen
        // The room changes with the screen's brightness, and nothing tells when.
        asking = Task { [weak self, weak screen] in
            while !Task.isCancelled, let self, let screen {
                // A little more than none, where the screen can: were nothing ever brighter than white, it might not make room at all.
                let room = max(Double(screen.currentEDRHeadroom), min(Double(screen.potentialEDRHeadroom), 1.3))
                let says = (room: room, headroom: Double(screen.potentialEDRHeadroom), isOwn: screen === UIScreen.main)
                self.screenSays.withLock { $0 = says }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        Self.running.withLock { $0 += 1 }
        let range = CAFrameRateRange(minimum: Float(min(hertz, 80)), maximum: Float(hertz), preferred: Float(hertz))
        if role == .game, drawing.now.quick {
            let quick = screen.displayLink(withTarget: self, selector: #selector(refresh)) ?? CADisplayLink(target: self, selector: #selector(refresh))
            // This one only tells of each refresh. Where to draw is asked for here, and what was drawn is shown as soon as the screen takes
            // it, where the other has a place for each picture two refreshes ahead.
            quick.preferredFrameRateRange = range
            quickLink = quick
            lead.withLock { $0 = Lead() }
            begin(quick: true) { quick.add(to: Self.loop, forMode: .default) }
            return
        }
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
        // One refresh is the least that can be asked for. The system adds what it needs itself.
        link.preferredFrameLatency = 1
        link.preferredFrameRateRange = range
        self.link = link
        begin(quick: false) { link.add(to: Self.loop, forMode: .default) }
    }

    /// The one before was ended on the same thread, so by now it has let go of the layer.
    private func begin(quick: Bool, _ add: @escaping () -> Void) {
        Self.loop.perform {
            // Made now, so that the figures don't cost a frame when they first appear.
            _ = Self.platePipeline; _ = Self.deepPlatePipeline
            self.isQuick = quick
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

    /// *Timing* was changed.
    private func change() {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.link != nil || self.quickLink != nil, let screen = self.screen, (self.quickLink != nil) != self.drawing.now.quick else { return }
                self.start(hertz: Int(self.hertz), on: screen)
            }
        }
    }

    /// A refresh has just begun. What is drawn before the next one can be shown then, if the system doesn't need longer.
    @objc private func refresh(_ link: CADisplayLink) {
        let asked = CACurrentMediaTime(), length = max(link.targetTimestamp - link.timestamp, 0.5 / hertz)
        let (skips, refreshes) = lead.withLock { ($0.skips(now: asked), $0.refreshes) }
        if skips { return }
        let left = (link.targetTimestamp - asked) * 1_000_000, alone = Self.running.withLock { $0 } == 1
        var pause = latch.withLock { alone ? $0.wait(left: min(left, length * 1_000_000)) : 0 }
        if pause > 100 { Self.sleep(until: asked + pause / 1_000_000) } else { pause = 0 }
        // The layer has only a few to draw on, and gets each back once nobody holds it any more.
        autoreleasepool {
            paint(at: link.timestamp + Double(refreshes) * length, by: link.targetTimestamp, asked: asked, pause: pause, since: link.timestamp, length: length, size: layer.drawableSize) { self.layer.nextDrawable() }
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
              size: CGSize(width: update.drawable.texture.width, height: update.drawable.texture.height)) { update.drawable }
    }

    /// Draws the picture that is due when the screen shows it `at`, which has to be done `by` then. `since`: when the refresh began, and its
    /// `length`, where nothing says for sure when the screen will show it.
    private func paint(at presentation: CFTimeInterval, by deadline: CFTimeInterval, asked: CFTimeInterval, pause: Double, since: CFTimeInterval? = nil, length: Double = 0, size: CGSize,
                       on next: () -> CAMetalDrawable?) {
        let state = drawing.now, ahead = max(0, presentation - asked) * 1_000_000
        if role == .game {
            if state.quick != isQuick { change() }
            if let news = latch.withLock({ $0.asked(ahead: ahead, refresh: 1_000_000 / hertz) }) {
                Log.shared.add(String(format: isQuick ? "Quick: the screen shows a picture %.1f refreshes after it was asked for, drawn within %.1f ms. Room above white: %.1f"
                    : "The system asks for a picture %.1f refreshes before it shows it, and wants it drawn within %.1f ms. Room above white: %.1f", news, (deadline - asked) * 1000, highlights.room ?? 0))
            }
        }
        let chosen = CACurrentMediaTime(), notice = max(0, presentation - chosen) * 1_000_000
        let target = GameStream.now &+ UInt64(notice)
        let fresh = role == .game ? pictures.next(at: target, notice: notice, refresh: 1_000_000 / hertz) : nil
        guard let picture = fresh ?? pictures.latest else { return }
        let earlier = role == .game && state.comparison == .before ? pictures.before : nil
        let bright = picture.facts.hdr || earlier?.facts.hdr == true
        let says = screenSays.withLock { $0 }, white = Highlights.white(headroom: says.headroom, isOwn: says.isOwn, isForced: state.forceHDR)
        let isOther = bright && (highlights.follow(says.room, after: chosen - lastDrawn) || white != self.white)
        if bright, white != self.white {
            self.white = white
            if role == .game { Log.shared.add(String(format: "HDR: ordinary white goes to this screen as %.2f%@", white, white == 1 ? "" : ", since the system sends 1 to it as 100 nits")) }
        }
        // Nothing new to see: leave the screen as it is, and the battery alone.
        if picture === lastPicture, state == lastState, size == lastSize, !isOther { return }
        guard let drawable = next() else { if fresh != nil { pictures.figures?.dropped(at: GameStream.now) }; return }
        let canvas = drawable.texture
        lastPicture = picture; lastState = state; lastSize = size; lastDrawn = chosen

        let result = prepareLayer(hdr: bright, for: canvas.pixelFormat)
        guard let commands = Self.queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = canvas
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(canvas.pixelFormat == Self.deep ? Self.deepPipeline : Self.pipeline)
        var held: [Any] = [picture]

        // The lens fills its window; which part it shows already has the window's shape.
        let frame = role == .lens ? CGRect(origin: .zero, size: size) : Self.frame(of: picture, in: size, fill: state.fill)
        if role == .game, let comparison = state.comparison {
            let cut = Int((frame.minX + frame.width * CGFloat(state.line)).rounded()).clamped(to: 0...Int(size.width))
            var other = picture, imitate: Float = 0
            switch comparison {
            case .halfColour: imitate = 1
            case .ordinaryRange: imitate = 2
            case .before: other = earlier ?? picture
            }
            held.append(other)
            if cut > 0 {
                encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: cut, height: Int(size.height)))
                held += draw(other, encoder, Self.frame(of: other, in: size, fill: state.fill), state, as: result, imitate: imitate)
            }
            if cut < Int(size.width) {
                encoder.setScissorRect(MTLScissorRect(x: cut, y: 0, width: Int(size.width) - cut, height: Int(size.height)))
                held += draw(picture, encoder, frame, state, as: result, imitate: 0)
            }
        } else {
            held += draw(picture, encoder, frame, state, as: result, imitate: 0)
            if role == .game, let plate = state.plate { lay(plate, encoder, on: size, deep: canvas.pixelFormat == Self.deep, as: result); held.append(plate) }
        }
        encoder.endEncoding()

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
    private enum Result: Float { case ordinary = 0, pq = 1, light = 2 }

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
        case .ordinary:
            // The PC's desktop is drawn for an ordinary (sRGB) screen.
            layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        case .light:
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)
        case .pq:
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
        look.levels.w = result != .ordinary && !picture.facts.hdr ? 1 : 0
        look.result.x = result.rawValue
        // Where HDR is forced, the system believes that there is no room at all.
        if result != .ordinary, let to = Highlights.bounds(made: Double(state.brightest), wished: Double(state.wished), own: Double(state.own), room: highlights.room, trusts: !state.forceHDR) {
            look.result.y = Float(to.peak) * max(1, state.glow); look.result.z = Float(to.room)
        }
        look.result.w = Float(white)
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

    private func lay(_ plate: Plate, _ encoder: MTLRenderCommandEncoder, on size: CGSize, deep: Bool, as result: Result) {
        var place = PlatePlace()
        place.frame = SIMD4(Float(plate.frame.minX / size.width), Float(plate.frame.minY / size.height), Float(plate.frame.width / size.width), Float(plate.frame.height / size.height))
        place.how.x = result.rawValue; place.how.y = Float(white)
        encoder.setRenderPipelineState(deep ? Self.deepPlatePipeline : Self.platePipeline)
        encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: size.width, height: size.height, znear: 0, zfar: 1))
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
    private let painter: Painter
    private let changed: ((GameSurface) -> Void)?
    /// What the log calls it.
    private let name: String
    private var looks: Task<Void, Never>?
    /// What was last seen of the screen beside its size.
    private var traits: ScreenTraits?
    /// How the device is folded, which can change the screen under the view.
    var fold: Model.Hinge? { didSet { if fold != oldValue { lookAgain() } } }

    init(role: Painter.Role, pictures: PictureQueue, drawing: Drawing, name: String, changed: ((GameSurface) -> Void)? = nil) {
        self.changed = changed
        self.name = name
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
        // A connected display is drawn in its mode's own pixels, which its scale doesn't always come to.
        var scale = screen.nativeScale
        if screen != UIScreen.main, let mode = screen.currentMode?.size, screen.bounds.width > 0 { scale = mode.width / screen.bounds.width }
        let native = screen.nativeBounds.size, points = screen.bounds.size
        scale = Panel.scale(native: Size(Int(native.width), Int(native.height)), width: points.width, height: points.height, reported: scale)
        if inner.contentsScale != scale { inner.contentsScale = scale }
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let isNew = size.width > 0 && size.height > 0 && inner.drawableSize != size
        if isNew {
            inner.drawableSize = size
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
        if let screen = window?.windowScene?.screen { painter.start(hertz: screen.maximumFramesPerSecond, on: screen) } else { painter.stop() }
        setNeedsLayout()
    }

    /// The picture's size in the panel's own pixels.
    var pixels: Size { Size(Int(inner.drawableSize.width), Int(inner.drawableSize.height)) }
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
