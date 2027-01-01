import DuoCore
import SwiftUI

/// Offers less while Wi-Fi is slow. It lies over the game for a few seconds, and takes no touch beside itself.
struct SlowNote: View {
    let offer: Int
    /// A big display only says it, and the button is on the device.
    var onDisplay = false
    /// The dials of a half folded device have no row for a controller, so there is always the button.
    var onDials = false
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player

    private var withPad: Bool { !onDials && (Staging.isOn ? Staging.words.contains("pad") : !model.pads.connected.isEmpty) }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Wi-Fi is slower than usual", systemImage: "wifi.exclamationmark").font(.footnote.weight(.semibold))
                if withPad { Text(verbatim: "Open the menu to use \(offer) Mbps").font(.caption) }
            }
            if !withPad, !onDisplay { Button("Use \(offer) Mbps" as String) { player.actOnSlow() }.buttonStyle(.glass).font(.footnote.weight(.semibold)) }
        }
        .lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 8).frame(minHeight: 44).glassEffect()
        .allowsHitTesting(!withPad && !onDisplay)
    }
}
