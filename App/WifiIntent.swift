import AppIntents
import DuoCore

/// The Shortcuts app can read how fast Wi-Fi is linked, which no app can. This takes it over, without opening DuoLight.
struct TellWifiSpeed: AppIntent {
    static let title: LocalizedStringResource = "Tell DuoLight the Wi-Fi speed"

    @Parameter(title: "Rate") var rate: String
    @Parameter(title: "Signal") var signal: String?
    @Parameter(title: "Channel") var channel: String?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let speed = WifiSpeed(rate: rate, channel: channel ?? "", signal: signal ?? "") else {
            Log.shared.add("Wi-Fi speed: none was told")
            return .result(value: "That had no Wi-Fi speed in it.")
        }
        Saved.write(speed, "wifi")
        Log.shared.add("Wi-Fi speed: \(speed.summary)\(speed.channel.map { ", channel \($0)" } ?? "")\(speed.signal.map { ", \($0) dBm" } ?? "")")
        return .result(value: speed.summary)
    }
}
