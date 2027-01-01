import AVFoundation
import DuoCore
import os
import UIKit

/// The shortest way to a connected display: what the PC sent goes into the system's video layer as it came, still packed. The layer unpacks it
/// and shows it. Nothing of it passes through Metal, and the layer has a window of its own with nothing else in it, as anything beside a video
/// can be a reason for the system to put the whole display's picture together anew, and so to enlarge and shrink it.
///
/// So nothing that DuoLight does to a picture counts here: neither *HDR brightness* and the other looks, nor the figures over the game.
/// PyroWave can't go this way, as only Metal unpacks it.
final class StraightWay: NSObject, @unchecked Sendable {
    static let shared = StraightWay()

    private final class Screenful: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var video: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    }
    private final class Plain: UIViewController {
        let screenful = Screenful()
        override func loadView() { view = screenful }
        override var prefersHomeIndicatorAutoHidden: Bool { true }
    }

    private struct Inside {
        var renderer: AVSampleBufferVideoRenderer?
        var failingSince: CFTimeInterval?, count = 0
    }
    private let inside = OSAllocatedUnfairLock(uncheckedState: Inside())
    @MainActor private var window: UIWindow?
    @MainActor private var pulse: CADisplayLink?
    @MainActor private var looks: Task<Void, Never>?

    /// Whether pictures are to come here instead of to the decoder.
    var isOpen: Bool { inside.withLockUnchecked { $0.renderer != nil } }

    /// Puts the window for it on the display.
    @MainActor func open(on scene: UIWindowScene) {
        guard window == nil else { return }
        let plain = Plain(), video = plain.screenful.video, screen = scene.screen
        plain.screenful.isUserInteractionEnabled = false
        video.backgroundColor = UIColor.black.cgColor
        video.isOpaque = true
        video.videoGravity = .resizeAspect
        video.preferredDynamicRange = .high
        let window = UIWindow(windowScene: scene)
        window.backgroundColor = .black
        window.rootViewController = plain
        window.isHidden = false
        self.window = window
        // It draws nothing. Without anyone who asks for it, the system may show fewer pictures a second.
        let hertz = Float(screen.maximumFramesPerSecond), pulse = screen.displayLink(withTarget: self, selector: #selector(beat))
        pulse?.preferredFrameRateRange = CAFrameRateRange(minimum: min(hertz, 80), maximum: hertz, preferred: hertz)
        pulse?.add(to: .main, forMode: .common)
        self.pulse = pulse
        inside.withLockUnchecked { $0 = Inside(renderer: video.sampleBufferRenderer) }
        Log.shared.add("Way to the display: straight through, without Metal")
        looks = Task { [weak screen] in
            for pause in [1.0, 3.0] {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled, let screen else { return }
                BigDisplay.say(screen, "Straight through")
            }
        }
    }

    @MainActor func close() {
        guard let window else { return }
        let renderer = inside.withLockUnchecked { (state: inout Inside) -> AVSampleBufferVideoRenderer? in defer { state = Inside() }; return state.renderer }
        renderer?.flush(removingDisplayedImage: true, completionHandler: nil)
        looks?.cancel(); looks = nil
        pulse?.invalidate(); pulse = nil
        window.isHidden = true
        self.window = nil
        Log.shared.add("Straight through: ended")
    }

    @objc private func beat() {}

    /// Hands a packed picture over. False when the layer needs a fresh key frame.
    func take(_ sample: CMSampleBuffer) -> Bool {
        guard let renderer = inside.withLockUnchecked({ $0.renderer }) else { return false }
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            let now = CACurrentMediaTime()
            let (isNew, isLong) = inside.withLockUnchecked { (state: inout Inside) -> (Bool, Bool) in
                let since = state.failingSince ?? now
                defer { state.failingSince = since }
                return (state.failingSince == nil, now - since > 3)
            }
            if isNew { Log.shared.add("Straight through: the system stopped taking pictures. \(renderer.error.map { "\($0)" } ?? "It gives no reason")") }
            if isLong {
                Log.shared.add("Straight through: given up. The picture goes the standard way from here on")
                inside.withLockUnchecked { $0.renderer = nil }
                DispatchQueue.main.async { BigDisplay.straight(false) }
                return false
            }
            renderer.flush()
            return false
        }
        if renderer.status == .rendering { inside.withLockUnchecked { $0.failingSince = nil } }
        if let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(all) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(all, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        renderer.enqueue(sample)
        let count = inside.withLockUnchecked { (state: inout Inside) -> Int in state.count += 1; return state.count }
        // Soon after the start, and then every 20 seconds or so.
        if count == 240 || count % 2400 == 0 {
            renderer.loadVideoPerformanceMetrics { metrics in
                guard let metrics else { return }
                Log.shared.add("Straight through: \(metrics.totalNumberOfFrames) pictures, \(metrics.numberOfFramesDisplayedUsingOptimizedCompositing) of them not put together with anything else, \(metrics.numberOfDroppedFrames) dropped, \(metrics.numberOfCorruptedFrames) broken")
            }
        }
        return true
    }
}
