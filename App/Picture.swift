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
    /// When the last piece of it came, and when it was decoded.
    let arrived: UInt64, ready: UInt64
    /// Milliseconds, with the time that it waited for the frame before it.
    var decode: Double { Double(ready &- min(arrived, ready)) / 1000 }

    init(_ planes: Planes, facts: PictureFacts, fullRange: Bool, stamp: UInt32, arrived: UInt64, ready: UInt64) {
        self.planes = planes; self.facts = facts; self.fullRange = fullRange; self.stamp = stamp; self.arrived = arrived; self.ready = ready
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
    private var waiting = Waiting<Picture>(style: .even, fps: 120, figures: nil)
    private(set) var figures: Figures?
    private var onScreen: Picture?
    private var kept: Picture?

    /// The last picture stays up while a new stream starts, so changing something never means a black screen.
    func begin(fps: Int, style: Pacer.Style, figures: Figures) {
        figures.watch {
            let device = ProcessInfo.processInfo
            let heat: Figures.Heat = switch device.thermalState { case .nominal: .normal; case .fair: .warm; case .serious: .hot; default: .critical }
            return (heat, device.isLowPowerModeEnabled)
        }
        lock.withLock { waiting = Waiting(style: style, fps: fps, figures: figures); self.figures = figures }
    }

    /// From the stream with these figures. One that is on its way out may still bring some, which are counted there and not shown.
    func add(_ picture: Picture, from source: Figures?) {
        source?.decoded(arrived: picture.arrived, ready: picture.ready)
        lock.withLock {
            guard source === figures else { return }
            waiting.add(picture, stamp: picture.stamp, arrived: picture.arrived, ready: picture.ready)
        }
    }

    /// A frame that isn't decoded, because so many newer ones wait behind it.
    func leaveOut(_ frame: EncodedFrame, from source: Figures?) {
        lock.withLock { if source === figures { waiting.leftOut(stamp: frame.stamp, arrived: frame.lastPacket, now: GameStream.now) } }
    }

    /// The frame to show next, or nil to leave the screen alone.
    func next(at target: UInt64, notice: Double, refresh: Double) -> Picture? {
        lock.withLock {
            guard let picture = waiting.next(at: target, notice: notice, refresh: refresh) else { return nil }
            onScreen = picture
            return picture
        }
    }

    private var wantsShades = false
    /// Has the next HDR picture that is drawn looked at, for the report.
    func measure() { lock.withLock { wantsShades = true } }
    func takeMeasure() -> Bool { lock.withLock { defer { wantsShades = false }; return wantsShades } }

    var style: Pacer.Style { get { lock.withLock { waiting.pacer.style } } set { lock.withLock { waiting.pacer.style = newValue } } }
    var latest: Picture? { lock.withLock { onScreen } }

    /// Holds on to the picture on the screen, to compare what follows with it.
    func keep() { lock.withLock { kept = onScreen } }
    func letGo() { lock.withLock { kept = nil } }
    var before: Picture? { lock.withLock { kept } }
    func clear() { lock.withLock { waiting.empty(); onScreen = nil; kept = nil } }
}
