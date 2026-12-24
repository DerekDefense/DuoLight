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

    func add(_ picture: Picture) {
        lock.withLock {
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
