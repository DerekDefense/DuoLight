/// How a picture that was drawn in red, green and blue is written as a video: brightness and two colours, ten bits, in the range that
/// videos keep to. Each of the three is `row.xyz · rgb + row.w`, as the value that is stored: ten bits at the top of sixteen, 0 to 1.
public struct VideoColours: Sendable, Equatable {
    public let brightness, blue, red: SIMD4<Float>

    /// `wide`: HDR's colours (BT.2020), otherwise an ordinary screen's (BT.709).
    public init(wide: Bool) {
        let r: Float = wide ? 0.2627 : 0.2126, b: Float = wide ? 0.0593 : 0.0722, g = 1 - r - b
        let step: Float = 64 / 65535
        brightness = SIMD4(r * 876 * step, g * 876 * step, b * 876 * step, 64 * step)
        let cb = 896 * step / (2 * (1 - b)), cr = 896 * step / (2 * (1 - r))
        blue = SIMD4(-r * cb, -g * cb, (1 - b) * cb, 512 * step)
        red = SIMD4((1 - r) * cr, -g * cr, -b * cr, 512 * step)
    }

    /// The ten bits that are stored for a colour. The shader does the same.
    public func stored(_ rgb: SIMD3<Float>) -> SIMD3<Int> {
        func bits(_ row: SIMD4<Float>) -> Int { Int(((row * SIMD4(rgb, 1)).sum() * 65535 / 64).rounded()) }
        return SIMD3(bits(brightness), bits(blue), bits(red))
    }
}
