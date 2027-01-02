import DuoCore
import SwiftUI

/// What this device can do, and a report that can be read before it is shared.
struct AboutView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showReport = false
    @State private var showLicences = false
    @State private var spot: Spot?       // where a controller is
    @State private var reading = ScrollPosition()
    @State private var depth = 0.0
    @State private var deepest = 0.0
    @Environment(\.shade) private var shade

    private enum Spot: CaseIterable { case report, licences }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in List {
                Section("This device") {
                    let device = model.player.device
                    LabeledContent("Screen", value: "\(Self.panel.text), \(Self.screen.maximumFramesPerSecond) Hz")
                    LabeledContent("HDR", value: Self.screen.potentialEDRHeadroom > 1.1 ? "About \(Ability.peak(headroom: Self.screen.potentialEDRHeadroom)) nits, up to \(String(format: "%.0f", Self.screen.potentialEDRHeadroom))× ordinary white" : "No")
                    LabeledContent("AV1", value: device.av1 ? "Yes" : "No")
                    LabeledContent("HEVC 4:4:4", value: device.hevcFullColour ? "Yes" : "No")
                    LabeledContent("PyroWave", value: device.pyrowave ? "Yes" : "No")
                }
                Section {
                    Button { showReport = true } label: { Label("Read the report", systemImage: "doc.text") }.listRowBackground(mark(.report))
                } footer: { Text("What happened since the app opened. No names, addresses or keys. Nothing leaves this device unless you share it.") }
                Section {
                    LabeledContent("Version", value: Diagnosis.number).id("version")
                    Button { showLicences = true } label: { Label("Licences", systemImage: "text.book.closed") }.listRowBackground(mark(.licences))
                    Link(destination: URL(string: "https://github.com/DerekDefense/DuoLight")!) { Label("Source code", systemImage: "safari") }
                } header: { Text("DuoLight") } footer: { Text("© 2026 the DuoLight contributors. DuoLight is free software: you may share and change it under the GNU General Public License, version 3. It comes with absolutely no warranty. It is an independent project, built on Moonlight’s streaming engine.") }
            }
            .onAppear { if Staging.name == "version" { Task { try? await Task.sleep(for: .seconds(1)); scroll.scrollTo("version", anchor: .top) } } } }
            .navigationTitle("About this device")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(isPresented: $showReport) {
                let text = Diagnosis.report(model)
                ScrollView { Text(text).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    .scrollPosition($reading)
                    .onScrollGeometryChange(for: Double.self) { Double($0.contentSize.height - $0.containerSize.height) } action: { _, now in deepest = now }
                    .navigationTitle("Report").toolbar { ShareLink(item: text) }
            }
            .navigationDestination(isPresented: $showLicences) { LicencesView() }
        }
        .onAppear { model.pads.pages[.about] = press; if Staging.name == "checks" { Task.detached { let r = PyroCheck.run(); print("CHECK \(r.name): \(String(format: "%.2f / %.2f ms", r.typical, r.slow)) \(r.note ?? "")") } }; if Staging.name == "licences" { showLicences = true }; if Staging.isOn { print("CHECK version \(Diagnosis.number)") } }
    }

    private func mark(_ one: Spot) -> Color? { spot == one ? shade.button.opacity(0.45) : nil }

    /// Up and down choose, and in the report they read on.
    private func press(_ press: Press) {
        if showReport || showLicences {
            if press == .back { showReport = false; showLicences = false; depth = 0 }
            else if showReport, press == .up || press == .down {
                depth = max(0, min(depth + (press == .down ? 220 : -220), deepest))
                withAnimation(.smooth(duration: 0.2)) { reading.scrollTo(y: depth) }
            }
            return
        }
        let all = Spot.allCases
        switch press {
        case .down: spot = spot.map { all[min(all.firstIndex(of: $0)! + 1, all.count - 1)] } ?? all[0]
        case .up: spot = spot.map { all[max(all.firstIndex(of: $0)! - 1, 0)] } ?? all[0]
        case .accept:
            switch spot {
            case .report: showReport = true
            case .licences: showLicences = true
            case nil: break
            }
        case .back: dismiss()
        default: break
        }
    }

    /// The screen the app is on now, which on a Duo is one of two.
    static var screen: UIScreen { UIApplication.shared.connectedScenes.compactMap { $0.session.role == .windowApplication ? ($0 as? UIWindowScene)?.screen : nil }.first ?? UIScreen() }
    static var panel: Size { panel(screen) }
    /// A screen's own pixels, wide side first.
    static func panel(_ screen: UIScreen) -> Size {
        let own = Panel.own(Size(Int(screen.nativeBounds.width), Int(screen.nativeBounds.height)))
        return Size(max(own.width, own.height), min(own.width, own.height))
    }

}

@MainActor enum Diagnosis {
    /// Such as 1.3.0-beta.2 (21). iOS's own number has no room for a beta, so the app carries the whole one beside it.
    static var number: String {
        func says(_ key: String) -> String? { Bundle.main.infoDictionary?[key] as? String }
        return "\(says("DuoLightNumber") ?? says("CFBundleShortVersionString") ?? "?") (\(says("CFBundleVersion") ?? "?"))"
    }

    private static var brightness: String {
        let screen = AboutView.screen
        return String(format: "%.3f, headroom %.2f of %.2f", Double(screen.brightness), Double(screen.currentEDRHeadroom), Double(screen.potentialEDRHeadroom))
    }

    static func report(_ model: Model) -> String {
        let player = model.player, f = player.figures, device = player.device
        var facts: [(String, String)] = [
            ("App", number),
            ("System", "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion) on \(UIDevice.current.model)"),
            ("Screen", "\(player.screen.name), \(device.pixels.text), \(device.hertz) Hz, HDR \(device.hdr ? "up to \(device.peak) nits" : "no")"),
            ("Brightness", brightness),
            ("Connection", player.way.name),
            ("Decodes", "AV1 \(device.av1 ? "yes" : "no"), HEVC 4:4:4 \(device.hevcFullColour ? "yes" : "no"), PyroWave \(device.pyrowave ? "yes" : "no")"),
        ]
        if let plan = player.plan {
            facts.append(("Asked for", "\(plan.codec.name) \(plan.size.text) \(plan.fps) fps \(plan.megabits) Mbps, \(plan.hdr ? "HDR" : "SDR"), \(plan.tenBit ? 10 : 8)-bit \(plan.fullColour ? "4:4:4" : "4:2:0")\(plan.peak.map { ", up to \($0) nits" } ?? ""), screen \(plan.ownScreen ? "of its own" : "as the TV")"))
            for (knob, note) in plan.notes { facts.append(("Gave way on \(knob.rawValue)", note)) }
        }
        if let p = f.picture {
            facts.append(("Arrived", "\(f.codec?.name ?? "?") \(p.width) × \(p.height), \(p.hdr ? "HDR" : "SDR"), \(p.bits)-bit \(p.fullColour ? "4:4:4" : "4:2:0"), \(String(format: "%.1f fps, %.1f Mbps", f.arrivingFPS, f.megabits))"))
            facts.append(("Shown", f.shownWords + ", \(f.repaired) of \(f.pieces) pieces repaired"))
            facts.append(("Delay", f.delayWords))
            facts.append(("Heat", f.heatWords))
        }
        if let s = player.shine { facts.append(("DuoShine", "\(s.version), \(s.stream?.encoder ?? "no stream"), capture \(s.stream?.capture ?? "?"), screen \(s.stream?.screen ?? s.screen ?? "?")")) }
        return Log.shared.report(facts: facts)
    }
}
