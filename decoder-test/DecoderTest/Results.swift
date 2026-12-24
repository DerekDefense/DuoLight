import Foundation

/// One clip as described in clips.json.
struct Clip: Decodable {
    let file: String
    let chroma: String
    let bits: Int
    let mbps: Int
    let parameterSets: [String]
    let frameSizes: [Int]
    let planeSums: [Int]

    var format: String { "\(bits)-bit \(chroma)" }
    /// The clips don't hit their bitrate exactly. This is what each one really has at 120 frames a second.
    var realMbps: Double {
        guard !frameSizes.isEmpty else { return 0 }
        return Double(frameSizes.reduce(0, +)) / Double(frameSizes.count) * 8 * Measurement.framesPerSecond / 1e6
    }
}

struct ClipList: Decodable {
    let width: Int
    let height: Int
    let clips: [Clip]
}

/// What one clip measured.
struct Measurement {
    enum Verdict: String {
        case easy = "Easy"
        case keepsUp = "Keeps up"
        case tooSlow = "Too slow"
        case failed = "Not possible"
    }

    /// Time from when a frame was due to when its picture was ready, at 120 frames a second.
    var typical = 0.0
    var slowest = 0.0 // 99 in 100 frames were quicker than this
    var fellBehind = false
    /// Frames a second when frames are handed over as fast as the decoder takes them.
    var topSpeed = 0.0
    var hardware = true
    var pictureCorrect = true
    var heat = "cool"
    var problem: String?

    static let framesPerSecond = 120.0
    static let frameTime = 1 / framesPerSecond

    var verdict: Verdict {
        if problem != nil { return .failed }
        if fellBehind || topSpeed < Self.framesPerSecond { return .tooSlow }
        return slowest <= Self.frameTime ? .easy : .keepsUp
    }

    mutating func setTimes(_ times: [Double]) {
        guard !times.isEmpty else { return }
        let sorted = times.sorted()
        typical = sorted[sorted.count / 2]
        slowest = sorted[min(sorted.count - 1, sorted.count * 99 / 100)]
    }
}

struct Result: Identifiable {
    let clip: Clip
    let measurement: Measurement
    var id: String { clip.file }
}

/// The sentence for each format, such as "10-bit 4:4:4: up to 500 Mbps".
func summary(of results: [Result], formats: [String]) -> [String] {
    formats.compactMap { format in
        let row = results.filter { $0.clip.format == format }.sorted { $0.clip.mbps < $1.clip.mbps }
        guard !row.isEmpty else { return nil }
        if row.allSatisfy({ $0.measurement.verdict == .failed }) { return "\(format): not possible on this device" }
        // Stop at the first bitrate that didn't keep up, even if a higher one did.
        let good = row.prefix { [.easy, .keepsUp].contains($0.measurement.verdict) }
        guard let best = good.last else { return "\(format): can't keep up with 120 fps" }
        return "\(format): up to \(best.clip.mbps) Mbps" + (best.measurement.hardware ? "" : ", without help from the video chip")
    }
}

/// The plain-text report to send back.
func report(device: String, notes: [String], results: [Result], formats: [String], size: String) -> String {
    var lines = ["DuoLight decoder test 1", device, "Clips: HEVC, \(size), 120 fps"] + notes + [""]
    lines += summary(of: results, formats: formats) + [""]
    lines.append("format, Mbps, real Mbps, verdict, typical ms, slowest ms, top fps, chip, picture, heat")
    for result in results {
        let m = result.measurement
        let start = "\(result.clip.format), \(result.clip.mbps), \(Int(result.clip.realMbps.rounded())), \(m.verdict.rawValue)"
        if let problem = m.problem {
            lines.append("\(start), \(problem)")
        } else {
            lines.append(String(format: "%@, %.1f, %.1f, %.0f, %@, %@, %@", start, m.typical * 1000, m.slowest * 1000, m.topSpeed,
                                m.hardware ? "yes" : "no", m.pictureCorrect ? "correct" : "WRONG", m.heat))
        }
    }
    return lines.joined(separator: "\n")
}
