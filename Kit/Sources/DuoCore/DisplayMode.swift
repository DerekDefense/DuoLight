/// Which of a display's modes to take. A display can offer a mode that is drawn larger than its panel and then shrunk, which is a mess
/// with fine patterns, so the most pixels aren't the best.
public enum DisplayMode {
    /// What no display is asked for more pixels than, unless a size is chosen.
    public static let largest = Size(3840, 2160)

    /// 4K if there is such a mode, else the smallest that is at least as wide and as high, else the largest, else the one that there is.
    public static func automatic(_ modes: [Size], current: Size?) -> Size? {
        if modes.contains(largest) { return largest }
        let area = { (one: Size, other: Size) in one.width * one.height < other.width * other.height }
        return modes.filter { $0.width >= largest.width && $0.height >= largest.height }.min(by: area) ?? modes.max(by: area) ?? current
    }

    /// Whether the system draws a display with just the pixels that it has: its points, times its scale, are the mode. Otherwise everything is
    /// put together larger and then shrunk, and no line of one pixel stays one.
    public static func isExact(_ mode: Size, points: (width: Double, height: Double), scale: Double) -> Bool {
        drawn(points: points, scale: scale) == mode
    }
    /// How large the system draws a display before it is made to fit.
    public static func drawn(points: (width: Double, height: Double), scale: Double) -> Size {
        Size(Int((points.width * scale).rounded()), Int((points.height * scale).rounded()))
    }

    /// The modes to go through to find an exact one, in order. First the one that there is, as it is. Then each other one of the same shape, and
    /// back again after each, because the way there may count. Then the other shapes, and back. Nothing that is narrower than 1,920 pixels.
    public static func trials(_ modes: [Size], current: Size?) -> [Size] {
        guard let home = current ?? automatic(modes, current: nil) else { return [] }
        var others: [Size] = []
        for mode in modes where mode != home && mode.width >= 1920 && !others.contains(mode) { others.append(mode) }
        let hasShape = { (mode: Size) in mode.width * home.height == mode.height * home.width }
        let rest = others.filter { !hasShape($0) }
        return [home] + others.filter(hasShape).flatMap { [$0, home] } + (rest.isEmpty ? [] : rest + [home])
    }

    /// How much larger what lies over the game is made on a display than on an iPad, as a TV is seen from further away. By the short side,
    /// in points: what is on a screen of 1080 is 1.4 times as large, and so it has the same room on every screen of one shape.
    public static func enlargement(width: Double, height: Double) -> Double { max(0.5, min(width, height) * 1.4 / 1080) }

    /// - height: what was chosen, if anything. Above the automatic mode there has to be a mode with exactly that height and the same
    ///   shape. A smaller picture keeps the mode and is enlarged by the app: no black screen, and the figures stay sharp.
    public static func choose(_ modes: [Size], current: Size?, height: Int?) -> Size? {
        guard let usual = automatic(modes, current: current), let height, height > usual.height else { return automatic(modes, current: current) }
        let shape = Double(usual.width) / Double(usual.height)
        return modes.first { $0.height == height && abs(Double($0.width) / Double($0.height) / shape - 1) < 0.01 } ?? usual
    }
}
