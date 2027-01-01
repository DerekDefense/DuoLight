import DuoCore
import SwiftUI

/// What this device can really do, measured on it, and a report that can be read before it is shared.
struct AboutView: View {
    /// The PC that is in front, which the tests are run with.
    let pc: PC?
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var results: [Probe.Timing] = []
    @State private var doing: String?
    @State private var showReport = false
    @State private var showLicences = false
    @State private var showTest = false
    @State private var spot: Spot?       // where a controller is
    @State private var reading = ScrollPosition()
    @State private var depth = 0.0
    @State private var deepest = 0.0
    @Environment(\.shade) private var shade
    private let modes = ModeTest.shared
    private var hasModes: Bool { model.hasDisplay || modes.isRunning || !modes.found.isEmpty || modes.patches > 0 }

    private enum Spot: CaseIterable { case test, check, modes, patches, film, report, licences }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in List {
                Section {
                    Button { showTest = true } label: { Label("Test your setup", systemImage: "gauge.with.dots.needle.67percent") }.listRowBackground(mark(.test))
                } footer: { Text("What your network and this device can do together with the PC.") }
                Section("This device") {
                    let device = model.player.device
                    LabeledContent("Screen", value: "\(Self.panel.text), \(Self.screen.maximumFramesPerSecond) Hz")
                    LabeledContent("HDR", value: Self.screen.potentialEDRHeadroom > 1.1 ? "About \(Ability.peak(headroom: Self.screen.potentialEDRHeadroom)) nits, up to \(String(format: "%.0f", Self.screen.potentialEDRHeadroom))× ordinary white" : "No")
                    LabeledContent("AV1", value: device.av1 ? "Yes" : "No")
                    LabeledContent("HEVC 4:4:4", value: device.hevcFullColour ? "Yes" : "No")
                    LabeledContent("PyroWave", value: device.pyrowave ? "Yes" : "No")
                }
                Section {
                    Button { check() } label: { HStack { Label(results.isEmpty ? "Check decoding speed" : "Check again", systemImage: "stopwatch"); Spacer(); if doing != nil { ProgressView() } } }.disabled(doing != nil).listRowBackground(mark(.check))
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
                } header: { Text("Can it keep up with 120 frames a second?") } footer: { Text("Takes about half a minute. Each frame has 8.3 ms. HEVC may take longer and still keep up, because the chip works on several at once; PyroWave may not.") }
                if hasModes { modesSection }
                Section {
                    Button { showReport = true } label: { Label("Read the report", systemImage: "doc.text") }.listRowBackground(mark(.report))
                } footer: { Text("What happened since the app opened, and the results above. No names, addresses or keys. Nothing leaves this device unless you share it.") }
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
                let text = Diagnosis.report(model, results)
                ScrollView { Text(text).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    .scrollPosition($reading)
                    .onScrollGeometryChange(for: Double.self) { Double($0.contentSize.height - $0.containerSize.height) } action: { _, now in deepest = now }
                    .navigationTitle("Report").toolbar { ShareLink(item: text) }
            }
            .navigationDestination(isPresented: $showLicences) { LicencesView() }
            .navigationDestination(isPresented: $showTest) { TestView(pc: pc, page: .about) }
        }
        .onDisappear { modes.stop() }
        .onAppear { model.pads.pages[.about] = press; if Staging.name == "checks" { check() }; if Staging.name == "licences" { showLicences = true }; if Staging.isOn { print("CHECK version \(Diagnosis.number)") } }
    }

    private var modesSection: some View {
        @Bindable var modes = self.modes
        return Section {
            job(.modes, .modes, "Test display modes", "tv")
            if modes.job == .modes { Text(modes.steps > 0 ? "Mode \(modes.step) of \(modes.steps)" : "Waiting for the display").foregroundStyle(.secondary) }
            ForEach(modes.found) { one in
                LabeledContent("\(one.id). \(one.asked.text)") { Text(one.words).foregroundStyle(one.wasTaken && one.isExact ? .green : .secondary) }
            }
            job(.patches, .patches, "Compare fine lines", "square.grid.3x2")
            if modes.patches > 0 {
                Picker("The most even one", selection: $modes.choice) {
                    Text("None yet").tag(0)
                    ForEach(1...modes.patches, id: \.self) { Text("\($0)").tag($0) }
                }
            }
            job(.film, .film, "Play fine lines as a film", "film")
            if let film = modes.film { FilmView(player: film).aspectRatio(16 / 9, contentMode: .fit) }
            if let isAlone = modes.filmIsAlone { Text(isAlone ? "The display has the film to itself." : "The display shows only a copy of this screen.").foregroundStyle(.secondary) }
            if let note = modes.note { Text(note).foregroundStyle(.orange) }
        } header: { Text("Connected display") } footer: { Text("For a display on which lines of one pixel are wavy, because iPadOS draws it larger and then shrinks it. *Test display modes* looks for a mode without that, in about two minutes. *Compare fine lines* shows numbered squares, each drawn to make up for one way of shrinking: choose the one that is the most even and has the clearest lines. *Play fine lines as a film* finds out whether films are shrunk too. The report has the details.") }
    }
    private func job(_ what: ModeTest.Job, _ place: Spot, _ name: String, _ symbol: String) -> some View {
        Button { toggle(what) } label: {
            HStack { Label(modes.job == what ? "Stop" : name, systemImage: modes.job == what ? "stop.fill" : symbol); Spacer(); if modes.job == what { ProgressView() } }
        }.disabled(modes.isRunning && modes.job != what).listRowBackground(mark(place))
    }
    private func toggle(_ what: ModeTest.Job) { if modes.job == what { modes.stop() } else { modes.start(what) } }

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
        let all = Spot.allCases.filter { ![.modes, .patches, .film].contains($0) || hasModes }
        switch press {
        case .down: spot = spot.map { all[min((all.firstIndex(of: $0) ?? 0) + 1, all.count - 1)] } ?? all[0]
        case .up: spot = spot.map { all[max((all.firstIndex(of: $0) ?? 0) - 1, 0)] } ?? all[0]
        case .accept:
            switch spot {
            case .test: showTest = true
            case .check: if doing == nil { check() }
            case .modes: toggle(.modes)
            case .patches: toggle(.patches)
            case .film: toggle(.film)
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

    private func check() {
        results = []; doing = "HEVC"
        let panel = Self.panel
        Task {
            if Staging.isOn { await add { PyroCheck.run() } }       // first, because nobody waits for the end there
            for name in ["444-10-150", "444-10-300", "444-10-500", "444-10-800"] { await add { Probe.hevc(name) } }
            doing = "PyroWave"
            if !Staging.isOn { await add { PyroCheck.run() } }      // it chooses how the next ones work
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
    /// Such as 1.3.0-beta.2 (21). iOS's own number has no room for a beta, so the app carries the whole one beside it.
    static var number: String {
        func says(_ key: String) -> String? { Bundle.main.infoDictionary?[key] as? String }
        return "\(says("DuoLightNumber") ?? says("CFBundleShortVersionString") ?? "?") (\(says("CFBundleVersion") ?? "?"))"
    }

    private static var brightness: String {
        let screen = AboutView.screen
        return String(format: "%.3f, headroom %.2f of %.2f", Double(screen.brightness), Double(screen.currentEDRHeadroom), Double(screen.potentialEDRHeadroom))
    }

    static func report(_ model: Model, _ results: [Probe.Timing] = []) -> String {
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
        for r in results { facts.append((r.name, String(format: "%.2f ms usually, %.2f ms at worst", r.typical, r.slow) + (r.note.map { ". " + $0 } ?? ""))) }
        return Log.shared.report(facts: facts)
    }
}
