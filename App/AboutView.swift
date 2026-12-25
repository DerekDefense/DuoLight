import DuoCore
import SwiftUI

/// What this device can really do, measured on it, and a report that can be read before it is shared.
struct AboutView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var results: [Probe.Timing] = []
    @State private var doing: String?
    @State private var showReport = false
    @State private var showLicences = false

    var body: some View {
        NavigationStack {
            List {
                Section("This device") {
                    let device = model.player.device
                    LabeledContent("Screen", value: "\(Self.panel.text), \(Self.screen.maximumFramesPerSecond) Hz")
                    LabeledContent("HDR", value: Self.screen.potentialEDRHeadroom > 1.1 ? "Up to \(String(format: "%.0f", Self.screen.potentialEDRHeadroom))× ordinary white" : "No")
                    LabeledContent("AV1", value: device.av1 ? "Yes" : "No")
                    LabeledContent("HEVC 4:4:4", value: device.hevcFullColour ? "Yes" : "No")
                    LabeledContent("PyroWave", value: device.pyrowave ? "Yes" : "No")
                }
                Section {
                    Button { check() } label: { HStack { Label(results.isEmpty ? "Check decoding speed" : "Check again", systemImage: "stopwatch"); Spacer(); if doing != nil { ProgressView() } } }.disabled(doing != nil)
                    if let doing { Text(doing).foregroundStyle(.secondary) }
                    ForEach(results, id: \.name) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(r.name).font(.subheadline)
                            if r.typical > 0 {
                                HStack(spacing: 6) {
                                    Image(systemName: r.slow < 1000 / 120 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(r.slow < 1000 / 120 ? .green : .orange)
                                    Text(String(format: "%.1f ms usually, %.1f ms at worst", r.typical, r.slow)).monospacedDigit()
                                }.font(.callout.weight(.semibold))
                            }
                            if let note = r.note { Text(note).font(.footnote).foregroundStyle(.orange) }
                        }
                    }
                } header: { Text("Can it keep up with 120 frames a second?") } footer: { Text("Takes about 20 seconds. Each frame has 8.3 ms. HEVC may take longer and still keep up, because the chip works on several at once; PyroWave may not.") }
                Section {
                    Button { showReport = true } label: { Label("Read the report", systemImage: "doc.text") }
                } footer: { Text("What happened since the app opened, and the results above. No names, addresses or keys. Nothing leaves this device unless you share it.") }
                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                    Button { showLicences = true } label: { Label("Licences", systemImage: "text.book.closed") }
                    Link(destination: URL(string: "https://github.com/DerekDefense/DuoLight")!) { Label("Source code", systemImage: "safari") }
                } header: { Text("DuoLight") } footer: { Text("© 2026 the DuoLight contributors. DuoLight is free software: you may share and change it under the GNU General Public License, version 3. It comes with absolutely no warranty. It is an independent project, built on Moonlight’s streaming engine.") }
            }
            .navigationTitle("About this device")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(isPresented: $showReport) {
                let text = Diagnosis.report(model, results)
                ScrollView { Text(text).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    .navigationTitle("Report").toolbar { ShareLink(item: text) }
            }
            .navigationDestination(isPresented: $showLicences) { LicencesView() }
        }
        .onAppear { if Staging.name == "checks" { check() }; if Staging.name == "licences" { showLicences = true } }
    }

    /// The screen the app is on now, which on a Duo is one of two.
    static var screen: UIScreen { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first ?? UIScreen() }
    static var panel: Size { let b = screen.nativeBounds; return Size(Int(max(b.width, b.height)), Int(min(b.width, b.height))) }

    private func check() {
        results = []; doing = "HEVC"
        let panel = Self.panel
        Task {
            for name in ["444-10-150", "444-10-300", "444-10-500", "444-10-800"] { await add { Probe.hevc(name) } }
            doing = "PyroWave"
            await add { Probe.pyrowave(size: panel, fullColour: false, bitsPerPixel: 1) }
            await add { Probe.pyrowave(size: panel, fullColour: true, bitsPerPixel: 1.6) }
            await add { Probe.pyrowave(size: Size(3840, 2160), fullColour: true, bitsPerPixel: 1.6) }
            doing = nil
        }
    }
    private func add(_ work: @escaping @Sendable () -> Probe.Timing) async {
        let result = await Task.detached(priority: .userInitiated) { work() }.value
        Log.shared.add("Check: \(result.name): \(String(format: "%.2f / %.2f ms", result.typical, result.slow)) \(result.note ?? "")")
        if Staging.isOn { print("CHECK \(result.name): \(String(format: "%.2f / %.2f ms", result.typical, result.slow)) \(result.note ?? "")") }
        results.append(result)
    }
}

@MainActor enum Diagnosis {
    static func report(_ model: Model, _ results: [Probe.Timing] = []) -> String {
        let player = model.player, f = player.figures, device = player.device
        var facts: [(String, String)] = [
            ("App", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"),
            ("System", "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion) on \(UIDevice.current.model)"),
            ("Screen", "\(player.screen.name), \(device.pixels.text), \(device.hertz) Hz, HDR \(device.hdr ? "yes" : "no")"),
            ("Decodes", "AV1 \(device.av1 ? "yes" : "no"), HEVC 4:4:4 \(device.hevcFullColour ? "yes" : "no"), PyroWave \(device.pyrowave ? "yes" : "no")"),
        ]
        if let plan = player.plan {
            facts.append(("Asked for", "\(plan.codec.name) \(plan.size.text) \(plan.fps) fps \(plan.megabits) Mbps, \(plan.hdr ? "HDR" : "SDR"), \(plan.tenBit ? 10 : 8)-bit \(plan.fullColour ? "4:4:4" : "4:2:0")"))
            for (knob, note) in plan.notes { facts.append(("Gave way on \(knob.rawValue)", note)) }
        }
        if let p = f.picture {
            facts.append(("Arrived", "\(f.codec?.name ?? "?") \(p.width) × \(p.height), \(p.hdr ? "HDR" : "SDR"), \(p.bits)-bit \(p.fullColour ? "4:4:4" : "4:2:0"), \(String(format: "%.1f fps, %.1f Mbps", f.arrivingFPS, f.megabits))"))
            facts.append(("Shown", String(format: "%.1f fps, %.1f ms uneven, %d frames lost, %d skipped, %d of %d pieces repaired", f.shownFPS, f.unevenness, f.lostFrames, f.skippedFrames, f.repaired, f.pieces)))
            facts.append(("Delay", String(format: "%.1f ms: PC %.1f, network %.1f, gathering %.1f, decoding %.1f (slowest %.1f), screen %.1f", f.total, f.pc ?? -1, f.network ?? -1, f.gather, f.decode, f.slowDecode, f.screen)))
        }
        if let s = player.shine { facts.append(("DuoShine", "\(s.version), \(s.stream?.encoder ?? "no stream"), capture \(s.stream?.capture ?? "?"), screen \(s.screen ?? "?")")) }
        for r in results { facts.append((r.name, String(format: "%.2f ms usually, %.2f ms at worst", r.typical, r.slow) + (r.note.map { ". " + $0 } ?? ""))) }
        return Log.shared.report(facts: facts)
    }
}
