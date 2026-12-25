import CoreVideo
import DuoCore
import Metal

/// A decoded frame on its way to the screen.
final class Picture: @unchecked Sendable {
    enum Planes {
        case buffer(CVPixelBuffer)
        /// Brightness and two colour planes, from PyroWave.
        case separate(PlaneSet)
    }
    let planes: Planes
    let facts: PictureFacts
    let fullRange: Bool
    let stamp: UInt32
    let ready: UInt64
    let decode: Double      // milliseconds
    var time = 0.0          // when it left the PC, on the PC's clock

    init(_ planes: Planes, facts: PictureFacts, fullRange: Bool, stamp: UInt32, ready: UInt64, decode: Double) {
        self.planes = planes; self.facts = facts; self.fullRange = fullRange; self.stamp = stamp; self.ready = ready; self.decode = decode
    }
}

extension Picture {
    /// The place in this picture where full colour, or HDR, adds the most, so that the eye can be taken there. From 0 to 1.
    func spot(for comparison: Comparison) -> SIMD2<Float>? {
        guard case .buffer(let buffer) = planes, comparison != .before, facts.fullColour || comparison != .halfColour,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let colour = comparison == .halfColour, plane = colour ? 1 : 0
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, plane), height = CVPixelBufferGetHeightOfPlane(buffer, plane)
        let bytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane), deep = facts.bits > 8
        let columns = 16, rows = 12
        var score = [Float](repeating: 0, count: columns * rows)
        for y in stride(from: 0, to: height, by: 3) {
            let line = base + y * bytes, row = y * rows / height * columns
            func value(_ i: Int) -> Float { deep ? Float(line.load(fromByteOffset: i * 2, as: UInt16.self)) / 65535 : Float(line.load(fromByteOffset: i, as: UInt8.self)) / 255 }
            if colour {
                // What sharing one colour between two pixels would lose. The faintest is only noise.
                for x in stride(from: 0, to: width - 1, by: 2) {
                    let lost = max(abs(value(x * 2) - value(x * 2 + 2)), abs(value(x * 2 + 1) - value(x * 2 + 3)))
                    if lost > 0.012 { score[row + x * columns / width] += lost }
                }
            } else {
                // How far it goes beyond paper white.
                for x in stride(from: 0, to: width, by: 4) { let v = value(x); if v > 0.6 { score[row + x * columns / width] += v - 0.6 } }
            }
        }
        // Each field with its neighbours, as the view shows more than one. Between equals, the one nearer the middle, where one looks.
        var best = (score: Float(0), column: 0, row: 0)
        for r in 0..<rows { for c in 0..<columns {
            var sum: Float = 0
            for i in max(0, r - 1)...min(rows - 1, r + 1) { for j in max(0, c - 1)...min(columns - 1, c + 1) { sum += score[i * columns + j] * (i == r && j == c ? 2 : 1) } }
            let away = (Float(r) + 0.5) / Float(rows) * 2 - 1
            sum *= max(0.1, 1 - 1.2 * away * away)
            if sum > best.score { best = (sum, c, r) }
        } }
        return best.score > 0.5 ? SIMD2((Float(best.column) + 0.5) / Float(columns), (Float(best.row) + 0.5) / Float(rows)) : nil
    }
}

/// Frames that are decoded and waiting, and the one on the screen now. Shared by every view of the game.
final class PictureQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Picture] = []
    private var pacer = Pacer(style: .even, fps: 120)
    private(set) var figures: Figures?
    private var onScreen: Picture?
    private var kept: Picture?

    /// The last picture stays up while a new stream starts, so changing something never means a black screen.
    func begin(fps: Int, style: Pacer.Style, figures: Figures) {
        lock.withLock { waiting = []; pacer = Pacer(style: style, fps: fps); self.figures = figures }
    }

    /// From the stream with these figures. One that is on its way out may still bring some, which are counted there and not shown.
    func add(_ picture: Picture, from source: Figures?) {
        source?.decoded()
        lock.withLock {
            guard source === figures else { return }
            picture.time = pacer.ready(stamp: picture.stamp, at: picture.ready)
            waiting.append(picture)
            if waiting.count > 8 { waiting.removeFirst(); figures?.skipped() }
        }
    }

    /// The frame to show next, or nil to leave the screen alone.
    func next(at target: UInt64, refresh: Double) -> Picture? {
        lock.withLock {
            guard let index = pacer.choose(waiting.map(\.time), at: target, refresh: refresh) else { return nil }
            for _ in 0..<index { figures?.skipped() }
            let picture = waiting[index]
            waiting.removeFirst(index + 1)
            onScreen = picture
            return picture
        }
    }

    var style: Pacer.Style { get { lock.withLock { pacer.style } } set { lock.withLock { pacer.style = newValue } } }
    var latest: Picture? { lock.withLock { onScreen } }

    /// Holds on to the picture on the screen, to compare what follows with it.
    func keep() { lock.withLock { kept = onScreen } }
    func letGo() { lock.withLock { kept = nil } }
    var before: Picture? { lock.withLock { kept } }
    func clear() { lock.withLock { waiting = []; onScreen = nil; kept = nil } }
}
