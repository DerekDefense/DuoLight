import Foundation

/// Holds a few milliseconds of sound between the network and the speakers.
public final class SoundRing: @unchecked Sendable {
    private let lock = NSLock()
    private var data = [Float](repeating: 0, count: 48000 * 2), channels = 2, capacity = 48000
    private var written = 0, taken = 0, cushion = 1440, filling = true, mix = false, gain: Float = 1
    /// When every channel is a source of its own: which of them have had this round, and where it started. Nil is silence.
    private var had: UInt32 = 0, round: Int?

    public init() {}

    public func reset(channels: Int, cushion: Int) {
        lock.withLock {
            self.channels = channels; self.cushion = cushion
            capacity = 48000; data = [Float](repeating: 0, count: capacity * channels)
            written = 0; taken = 0; filling = true; had = 0; round = nil
        }
    }
    public func set(cushion: Int) { lock.withLock { self.cushion = cushion; filling = true } }
    public func wanted(mixDown: Bool) { lock.withLock { mix = mixDown; filling = true; had = 0; round = nil } }

    /// How loud `read(into:)` is. For sound that goes straight to the speakers, without a mixer that could do it.
    public func set(gain: Float) { lock.withLock { self.gain = gain } }

    public func write(_ samples: UnsafePointer<Float>, frames: Int) {
        lock.withLock {
            for i in 0..<frames {
                let at = (written + i) % capacity * channels
                for c in 0..<channels { data[at + c] = samples[i * channels + c] }
            }
            written += frames
            // The PC's clock and this one differ slightly. When too much has piled up, catch up in one small step.
            if written - taken > cushion * 2 + 960 { taken = written - cushion }
        }
    }

    /// The start of the next stretch, or nil while there is too little.
    private func next(_ frames: Int) -> Int? {
        if filling, written - taken >= max(cushion, frames) { filling = false }
        if !filling, written - taken < frames { filling = true }
        guard !filling else { return nil }
        defer { taken += frames }
        return taken
    }

    /// All channels at once, or mixed down to two, or 7.1 for the six speakers of 5.1.
    public func read(into out: [UnsafeMutablePointer<Float>], frames: Int) {
        lock.withLock {
            guard let from = next(frames) else { for o in out { o.update(repeating: 0, count: frames) }; return }
            for i in 0..<frames {
                let at = (from + i) % capacity * channels
                if mix, out.count > 1 {
                    // Standard proportions: centre and surrounds 3 dB down, scaled so nothing clips.
                    var l = data[at] + 0.707 * data[at + 2] + 0.5 * data[at + 3] + 0.707 * data[at + 4]
                    var r = data[at + 1] + 0.707 * data[at + 2] + 0.5 * data[at + 3] + 0.707 * data[at + 5]
                    if channels == 8 { l += 0.707 * data[at + 6]; r += 0.707 * data[at + 7] }
                    out[0][i] = max(-1, min(1, l * 0.5)); out[1][i] = max(-1, min(1, r * 0.5))
                } else if channels == 8, out.count == 6 {
                    for c in 0..<4 { out[c][i] = data[at + c] * gain }
                    // Back and side share the pair that there is.
                    for c in 4..<6 { out[c][i] = max(-1, min(1, 0.707 * (data[at + c] + data[at + c + 2]))) * gain }
                } else { for c in 0..<out.count { out[c][i] = c < channels ? data[at + c] * gain : 0 } }
            }
        }
    }

    /// One channel. The first to ask in a round decides for all, whichever it is, so they never drift apart.
    public func read(channel: Int, into out: UnsafeMutablePointer<Float>, frames: Int) {
        lock.withLock {
            guard let round = turn(of: channel, frames) else { out.update(repeating: 0, count: frames); return }
            for i in 0..<frames { out[i] = data[(round + i) % capacity * channels + channel] }
        }
    }

    /// What is in front, for two ears: left and right exactly as the game made them, and the centre and the bass in both.
    /// Takes the turn of the first channel, beside others that ask for one channel each.
    public func readFront(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        lock.withLock {
            guard let round = turn(of: 0, frames) else { left.update(repeating: 0, count: frames); right.update(repeating: 0, count: frames); return }
            for i in 0..<frames {
                let at = (round + i) % capacity * channels, both = 0.707 * (data[at + 2] + data[at + 3])
                left[i] = data[at] + both; right[i] = data[at + 1] + both
            }
        }
    }

    private func turn(of channel: Int, _ frames: Int) -> Int? {
        let bit: UInt32 = 1 << UInt32(channel)
        if had == 0 || had & bit != 0 { had = 0; round = next(frames) }
        had |= bit
        return round
    }
}
