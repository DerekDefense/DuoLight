import DuoCore
import Metal
import os
import QuartzCore
import simd

/// The game for a display that the system draws larger than it is and then shrinks, drawn so that it comes out right. See `Shrink.Correction`.
///
/// The game is painted with the display's own pixels first, in numbers as an ordinary screen has them, which for HDR go on above 1. Two steps make the
/// layer's points of it, across and then down. How the system shrinks HDR isn't known. Made up for in these numbers it comes out closer than without,
/// or no worse, whether it shrinks those, PQ or light.
final class Corrected: @unchecked Sendable {
    private struct Step { var how = SIMD4<Int32>() }
    private struct Table { let points: Int, pixels: Int, first: MTLBuffer, weights: MTLBuffer }

    /// The display's pixels, and the points that the system shrinks to those.
    let shown: CGSize, drawn: CGSize
    private let across: (points: Int, pixels: Int), down: (points: Int, pixels: Int)
    // The thread that draws has all of the following to itself.
    private var tables: (strength: Int, across: Table, down: Table)?
    private var painted: MTLTexture?, between: MTLTexture?
    private let tally = OSAllocatedUnfairLock(initialState: Tally())

    private static let ordinary = made(for: .bgr10a2Unorm), deep = made(for: .rgba16Float)
    private static func made(for format: MTLPixelFormat) -> MTLRenderPipelineState {
        let library = GPU.device.makeDefaultLibrary()!, d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "cover"); d.fragmentFunction = library.makeFunction(name: "correct")
        d.colorAttachments[0].pixelFormat = format
        return try! GPU.device.makeRenderPipelineState(descriptor: d)
    }
    /// Made before they are needed, so that they don't cost a frame.
    static func prepare() { _ = ordinary; _ = deep }

    /// Nil where nothing is shrunk, or not in a way that repeats.
    init?(shown: CGSize, drawn: CGSize) {
        guard let across = Shrink.period(drawn: Int(drawn.width), shown: Int(shown.width)), let down = Shrink.period(drawn: Int(drawn.height), shown: Int(shown.height)) else { return nil }
        self.shown = shown; self.drawn = drawn; self.across = across; self.down = down
    }

    /// What the game is to be painted on.
    func canvas(deep: Bool) -> MTLTexture? { Self.texture(&painted, shown, deep: deep) }

    private static func texture(_ there: inout MTLTexture?, _ size: CGSize, deep: Bool) -> MTLTexture? {
        let format = deep ? MTLPixelFormat.rgba16Float : .bgr10a2Unorm
        if let there, there.pixelFormat == format { return there }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Int(size.width), height: Int(size.height), mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        there = GPU.device.makeTexture(descriptor: d)
        return there
    }

    private static func table(_ period: (points: Int, pixels: Int), _ strength: Int) -> Table? {
        let one = Shrink.correction(points: period.points, pixels: period.pixels, strength: strength), first = one.first.map(Int32.init), weights = one.weights.map(Float.init)
        guard let a = GPU.device.makeBuffer(bytes: first, length: first.count * 4), let b = GPU.device.makeBuffer(bytes: weights, length: weights.count * 4) else { return nil }
        return Table(points: one.points, pixels: one.pixels, first: a, weights: b)
    }

    /// From the painted canvas onto the layer's. `takes`: what the layer takes, by the shader's number.
    func draw(onto target: MTLTexture, takes: Float, strength: Int, _ commands: MTLCommandBuffer) {
        if tables?.strength != strength {
            guard let a = Self.table(across, strength), let b = Self.table(down, strength) else { return }
            tables = (strength, a, b)
        }
        let isDeep = target.pixelFormat == .rgba16Float
        guard let tables, let painted, let between = Self.texture(&self.between, CGSize(width: drawn.width, height: shown.height), deep: painted.pixelFormat == .rgba16Float) else { return }
        func step(_ from: MTLTexture, _ to: MTLTexture, _ table: Table, down: Bool, takes: Int32, deep: Bool) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = to
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            var step = Step(how: SIMD4(Int32(table.points), Int32(table.pixels), down ? 1 : 0, takes))
            encoder.setRenderPipelineState(deep ? Self.deep : Self.ordinary)
            encoder.setFragmentBytes(&step, length: MemoryLayout<Step>.stride, index: 0)
            encoder.setFragmentBuffer(table.first, offset: 0, index: 1)
            encoder.setFragmentBuffer(table.weights, offset: 0, index: 2)
            encoder.setFragmentTexture(from, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        step(painted, between, tables.across, down: false, takes: -1, deep: between.pixelFormat == .rgba16Float)
        step(between, target, tables.down, down: true, takes: Int32(takes), deep: isDeep)
    }

    /// How long the graphics chip has for it, which a report should say.
    private struct Tally { var what = "", count = 0, sum = 0.0, most = 0.0, late = 0 }
    func count(_ took: Double, late: Bool, strength: Int, hdr: Bool) {
        let what = "strength \(strength)\(hdr ? ", HDR" : "")"
        let done = tally.withLock { tally -> Tally? in
            if tally.what != what { tally = Tally(what: what) }
            tally.count += 1; tally.sum += took; tally.most = max(tally.most, took); tally.late += late ? 1 : 0
            return tally.count == 600 ? tally : nil
        }
        if let done { Log.shared.add(String(format: "Corrected, \(what): %d pictures, each %.1f ms on the graphics chip, at most %.1f. %d were done too late", done.count, done.sum / Double(done.count) * 1000, done.most * 1000, done.late)) }
    }
}
