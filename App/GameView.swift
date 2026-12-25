import AVFoundation
import DuoCore
import Metal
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
        var brightest: Float = 1000, darkest: Float = 0.0001
    }
    private let lock = NSLock()
    private var state = State()
    var now: State { get { lock.withLock { state } } set { lock.withLock { state = newValue } } }

    func use(_ setup: Setup) {
        lock.withLock {
            state.glow = Float(setup.number(.glow) / 100)
            state.vividness = Float(setup.number(.vividness) / 100)
            state.shadows = Float(setup.number(.shadows) / 100)
            state.sharpen = Float(setup.number(.sharpen) / 100)
            state.crisp = setup.choice(.upscale) == "crisp"
            state.fill = setup.choice(.fit) == "fill"
        }
    }
}

struct Look {
    var fromY = SIMD4<Float>(), fromCb = SIMD4<Float>(), fromCr = SIMD4<Float>()
    var levels = SIMD4<Float>(), area = SIMD4<Float>(0, 0, 1, 1), taste = SIMD4<Float>(), luma = SIMD4<Float>(), flags = SIMD4<Float>()
}

/// Draws one view of the game: the game itself, or the lens on a part of it.
final class Painter: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    enum Role { case game, lens }

    private static let queue = GPU.device.makeCommandQueue()!
    private static let pipeline: MTLRenderPipelineState = {
        let library = GPU.device.makeDefaultLibrary()!, d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "cover")
        d.fragmentFunction = library.makeFunction(name: "paint")
        d.colorAttachments[0].pixelFormat = .bgr10a2Unorm
        return try! GPU.device.makeRenderPipelineState(descriptor: d)
    }()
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
    private var link: CAMetalDisplayLink?
    private var cache: CVMetalTextureCache?
    private var layerIsHDR: Bool?, layerPeak: Float = 0
    private var lastState: Drawing.State?, lastPicture: Picture?, lastSize = CGSize.zero
    private(set) var hertz = 120.0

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

    func start(hertz: Int) {
        stop()
        self.hertz = Double(hertz)
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
        // One refresh of notice is the least the system allows, and so the least delay.
        link.preferredFrameLatency = 1
        link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(min(hertz, 80)), maximum: Float(hertz), preferred: Float(hertz))
        self.link = link
        Self.loop.perform { link.add(to: Self.loop, forMode: .default) }
        CFRunLoopWakeUp(Self.loop.getCFRunLoop())
    }

    func stop() {
        guard let link else { return }
        self.link = nil
        link.isPaused = true
        Self.loop.perform { link.invalidate() }
        CFRunLoopWakeUp(Self.loop.getCFRunLoop())
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let toScreen = update.targetPresentationTimestamp - CACurrentMediaTime()
        let target = GameStream.now &+ UInt64(max(0, toScreen) * 1_000_000)
        let state = drawing.now, size = CGSize(width: update.drawable.texture.width, height: update.drawable.texture.height)
        let fresh = role == .game ? pictures.next(at: target, refresh: 1_000_000 / hertz) : nil
        guard let picture = fresh ?? pictures.latest else { return }
        // Nothing new to see: leave the screen as it is, and the battery alone.
        if picture === lastPicture, state == lastState, size == lastSize { return }
        lastPicture = picture; lastState = state; lastSize = size

        let earlier = role == .game && state.comparison == .before ? pictures.before : nil
        let bright = picture.facts.hdr || earlier?.facts.hdr == true
        prepareLayer(hdr: bright, state)
        guard let commands = Self.queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = update.drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(Self.pipeline)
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
                held += draw(other, encoder, Self.frame(of: other, in: size, fill: state.fill), state, onHDR: bright, imitate: imitate)
            }
            if cut < Int(size.width) {
                encoder.setScissorRect(MTLScissorRect(x: cut, y: 0, width: Int(size.width) - cut, height: Int(size.height)))
                held += draw(picture, encoder, frame, state, onHDR: bright, imitate: 0)
            }
        } else {
            held += draw(picture, encoder, frame, state, onHDR: bright, imitate: 0)
        }
        encoder.endEncoding()

        if fresh != nil {
            let figures = pictures.figures
            #if targetEnvironment(simulator)
            figures?.shown(at: GameStream.now, decode: picture.decode, wait: Double(Int64(GameStream.now) - Int64(picture.ready)) / 1000)   // it can't tell when
            #else
            update.drawable.addPresentedHandler { drawable in
                guard drawable.presentedTime > 0 else { figures?.skipped(); return }
                let ago = CACurrentMediaTime() - drawable.presentedTime
                let at = GameStream.now &- UInt64(max(0, ago) * 1_000_000)
                figures?.shown(at: at, decode: picture.decode, wait: Double(Int64(at) - Int64(picture.ready)) / 1000)
            }
            #endif
        }
        commands.addCompletedHandler { _ in withExtendedLifetime(held) {} }
        commands.present(update.drawable)
        commands.commit()
    }

    private func prepareLayer(hdr: Bool, _ state: Drawing.State) {
        guard hdr != layerIsHDR || (hdr && state.brightest != layerPeak) else { return }
        layerIsHDR = hdr; layerPeak = state.brightest
        // The PC's desktop is drawn for an ordinary (sRGB) screen, and HDR10 is passed on untouched for the system to fit to the panel.
        layer.colorspace = CGColorSpace(name: hdr ? CGColorSpace.itur_2100_PQ : CGColorSpace.sRGB)
        layer.wantsExtendedDynamicRangeContent = hdr
        // Apple: 10,000 for a format whose values end at 1.
        layer.edrMetadata = hdr ? CAEDRMetadata.hdr10(minLuminance: state.darkest, maxLuminance: state.brightest, opticalOutputScale: 10_000) : nil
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

    private func draw(_ picture: Picture, _ encoder: MTLRenderCommandEncoder, _ frame: CGRect, _ state: Drawing.State, onHDR: Bool, imitate: Float) -> [Any] {
        guard let (textures, held) = textures(of: picture) else { return [] }
        var look = Self.colours(picture)
        look.luma = SIMD4(Float(textures[0].width), Float(textures[0].height), Float(textures[1].width), Float(textures[1].height))
        look.levels.w = onHDR && !picture.facts.hdr ? 1 : 0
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

    init(role: Painter.Role, pictures: PictureQueue, drawing: Drawing, changed: ((GameSurface) -> Void)? = nil) {
        self.changed = changed
        painter = Painter(layer: inner, role: role, pictures: pictures, drawing: drawing)
        super.init(frame: .zero)
        layer.addSublayer(inner)
        isUserInteractionEnabled = false
        backgroundColor = .black
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let screen = window?.windowScene?.screen else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inner.frame = bounds
        inner.contentsScale = screen.nativeScale
        let size = CGSize(width: (bounds.width * screen.nativeScale).rounded(), height: (bounds.height * screen.nativeScale).rounded())
        if size.width > 0, size.height > 0, inner.drawableSize != size { inner.drawableSize = size }
        CATransaction.commit()
        changed?(self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.windowScene?.screen { painter.start(hertz: screen.maximumFramesPerSecond) } else { painter.stop() }
        setNeedsLayout()
    }

    /// The picture's size in the panel's own pixels.
    var pixels: Size { Size(Int(inner.drawableSize.width), Int(inner.drawableSize.height)) }
}

struct GameSurfaceView: UIViewRepresentable {
    var role = Painter.Role.game
    let pictures: PictureQueue, drawing: Drawing
    var changed: ((GameSurface) -> Void)?
    func makeUIView(context: Context) -> GameSurface { GameSurface(role: role, pictures: pictures, drawing: drawing, changed: changed) }
    func updateUIView(_ view: GameSurface, context: Context) {}
}
