import DuoCore
import SwiftUI

/// *Test your setup*: what the network carries, what this device decodes, what to set, and how fast Wi-Fi is linked.
struct TestView: View {
    let pc: PC?
    /// The page under this one. A controller's presses come here for as long as this one is up.
    let page: HomeView.Sheet
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.shade) private var shade
    @State private var tester = Tester()
    /// The decoder's knobs, once one was turned. Until then they are what is set.
    @State private var turned: DecoderWish?
    @State private var spot: Spot?       // where a controller is
    @State private var under: ((Press) -> Void)?

    private enum Row: CaseIterable { case codec, resolution, height, speed, megabits, colour, hdr, length }
    private enum Spot: Hashable { case best, useBest, network, step(Int), use, useSlow, earlier(Int), knob(Row), run, most, result(Int), guide(Int), open }

    private var wish: DecoderWish { turned ?? DecoderWish(tester.setup) }
    /// The result that is shown: the last on the way that is used now.
    private var last: NetworkResult? { tester.history.latest(tester.way) }
    private var earlier: [NetworkResult] { Array(tester.history.all(tester.way).dropFirst()) }
    private var rows: [Row] { Row.allCases.filter { $0 != .height || wish.resolution == "own" } }
    private var canFindMost: Bool { tester.codecs.contains(.pyrowave) }

    var body: some View {
        ScrollViewReader { scroll in
            List {
                if !tester.asked { Section { HStack(spacing: 10) { ProgressView(); Text("Asking the PC…") } } }
                else if let missing = tester.missing { Section { Text(missing) } }
                else { best; network; decoder }
                wifi
            }
            .onChange(of: spot) { withAnimation(.smooth(duration: 0.2)) { if let spot { scroll.scrollTo(spot, anchor: .center) } } }
            .onAppear {
                guard Staging.words.first == "test" else { return }
                tester.pose(Staging.words)
                let at: Spot? = switch Staging.words.dropFirst().first { case "network": .step(5); case "decoder": .result(0); case "wifi": .open; default: nil }
                if let at { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { scroll.scrollTo(at, anchor: .bottom) } }
            }
        }
        .safeAreaInset(edge: .bottom) { if !model.pads.connected.isEmpty { hints } }
        .navigationTitle("Test your setup").navigationBarTitleDisplayMode(.inline)
        .task(id: pc.flatMap { model.info($0) }) { await tester.look(at: pc) }
        .onAppear { if under == nil { under = model.pads.pages[page] }; model.pads.pages[page] = press; tester.readWifi() }
        .onDisappear { tester.stop(); model.pads.pages[page] = under }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in tester.stop() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in tester.readWifi() }
    }

    // MARK: Parts

    private var best: some View {
        Section {
            button(tester.job == .best ? "Stop" : "Find the best settings", tester.job == .best ? "stop.fill" : "wand.and.stars", .best) { act(.best) }
                .disabled(tester.job != nil && tester.job != .best)
            if tester.job == .best { progress }
            problem(.best)
            if let card = tester.card {
                VStack(alignment: .leading, spacing: 6) {
                    if let advice = card.advice { Text(verbatim: "\(card.way == .cable ? "By cable" : "By Wi-Fi"): \(advice.codec.name), \(advice.megabits) Mbps").font(.title3.weight(.bold)) }
                    Text(card.words).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if card.advice != nil {
                    button(card.used ? "Set for every game" : "Use for \(card.way == .cable ? "cable" : "Wi-Fi")", card.used ? "checkmark" : "square.and.arrow.down", .useBest) { act(.useBest) }
                        .disabled(card.used)
                }
            }
        } footer: { Text("Tests the network and then this device, which takes a minute or two. Nothing is changed until you say so.") }
    }

    private var network: some View {
        Section {
            button(tester.job == .network ? "Stop" : "Start", tester.job == .network ? "stop.fill" : "play.fill", .network) { act(.network) }
                .disabled(tester.job != nil && tester.job != .network)
            if tester.job == .network { progress }
            problem(.network)
            ForEach(Array(shownSteps.enumerated()), id: \.offset) { i, step in row(step).id(Spot.step(i)).listRowBackground(mark(.step(i))) }
            if tester.job != .network, let last {
                VStack(alignment: .leading, spacing: 4) {
                    Text(last.words).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if let links = last.linkWords { Text(links).font(.footnote).foregroundStyle(.secondary) }
                    Text("\(last.way == .cable ? "By cable" : "By Wi-Fi"), \(last.date.formatted(date: .abbreviated, time: .shortened))").font(.footnote).foregroundStyle(.secondary)
                }
                if last.held > 0 {
                    let advised = tester.advised(last), used = tester.isUsed(last)
                    button("Use for \(last.way == .cable ? "cable" : "Wi-Fi"): \(advised.codec.name), \(advised.megabits) Mbps", used ? "checkmark" : "square.and.arrow.down", .use) { act(.use) }
                    if last.way == .wireless {
                        button("Use when Wi-Fi is slow: \(advised.megabits) Mbps", tester.isUsedWhenSlow(last) ? "checkmark" : "tortoise", .useSlow) { act(.useSlow) }
                    }
                }
            }
            ForEach(Array(earlier.enumerated()), id: \.offset) { i, result in
                LabeledContent(result.date.formatted(date: .abbreviated, time: .shortened)) { Text(verbatim: "Held \(result.held) Mbps").monospacedDigit() }
                    .font(.footnote).id(Spot.earlier(i)).listRowBackground(mark(.earlier(i)))
            }
        } header: { Label("Network", systemImage: tester.way.symbol) } footer: {
            Text("The PC sends more and more, and this device counts what arrives, over the connection that is used now. About half a minute.")
        }
    }

    private var shownSteps: [StepResult] { tester.job == .network || tester.job == .best ? tester.steps : last?.steps ?? [] }

    private func row(_ step: StepResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: step.good ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(step.good ? .green : .orange)
                .accessibilityLabel(step.good ? "Good" : "Not good")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(step.megabits) Mbps\(step.held ? ", held \(Int(step.seconds)) s" : "")").font(.callout.weight(.semibold)).monospacedDigit()
                Text(String(format: "%.2f%% lost · delay %.1f ms · jitter %.1f ms · pause %.0f ms", step.lost, step.delay, step.jitter, step.pause))
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var decoder: some View {
        Section {
            ForEach(rows, id: \.self) { knob($0).id(Spot.knob($0)).listRowBackground(mark(.knob($0))) }
            button(tester.job == .decoder ? "Stop" : "Run", tester.job == .decoder ? "stop.fill" : "play.fill", .run) { act(.run) }
                .disabled(tester.job != nil && tester.job != .decoder)
            if canFindMost { button("Find the most", "arrow.up.to.line", .most) { act(.most) }.disabled(tester.job != nil) }
            if tester.job == .decoder { progress }
            problem(.decoder)
            ForEach(Array(tester.runs.enumerated()), id: \.element.id) { i, run in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: run.holds ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(run.holds ? .green : .orange)
                        Text(run.sentence).fixedSize(horizontal: false, vertical: true)
                    }.font(.callout.weight(.semibold))
                    Text(run.title).font(.footnote).monospacedDigit()
                    Text(run.details).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .id(Spot.result(i)).listRowBackground(mark(.result(i)))
            }
        } header: { Label("Decoder", systemImage: "cpu") } footer: {
            Text("The PC makes a short clip, and this device decodes it again and again, without showing it. Find the most looks for the largest bitrate of PyroWave with the rest as it is.")
        }
    }

    @ViewBuilder private func knob(_ row: Row) -> some View {
        switch row {
        case .codec: Picker("Codec", selection: value(\.codec)) { ForEach(tester.codecs, id: \.self) { Text($0.name).tag($0) } }
        case .resolution: Picker("Resolution", selection: value(\.resolution)) { ForEach(choices(.resolution), id: \.value) { Text($0.name).tag($0.value) } }
        case .height: Picker("Own height", selection: value(\.ownHeight)) { ForEach(numbers(.ownHeight), id: \.self) { Text(verbatim: "\($0)").tag($0) } }
        case .speed: Picker("Frame rate", selection: value(\.fps)) { ForEach(speeds, id: \.self) { Text(verbatim: "\($0) fps").tag($0) } }
        case .megabits: Picker("Bitrate", selection: value(\.megabits)) { ForEach(numbers(.megabits), id: \.self) { Text(verbatim: "\($0) Mbps").tag($0) } }
        case .colour: Toggle("Full colour (4:4:4)", isOn: value(\.fullColour))
        case .hdr: Toggle("HDR", isOn: value(\.hdr))
        case .length: Picker("Length", selection: value(\.long)) { Text("5 seconds").tag(false); Text("1 minute, for heat").tag(true) }
        }
    }

    private func value<T>(_ path: WritableKeyPath<DecoderWish, T>) -> Binding<T> {
        Binding(get: { wish[keyPath: path] }, set: { var now = wish; now[keyPath: path] = $0; turned = now })
    }
    private func choices(_ knob: Knob) -> [(value: String, name: String)] {
        if case .choices(let all) = Dials.info(knob).range { all.map { (value: $0.0, name: $0.1) } } else { [] }
    }
    private func numbers(_ knob: Knob) -> [Int] { if case .steps(let all, _) = Dials.info(knob).range { all.map { Int($0) } } else { [] } }
    private var speeds: [Int] { numbers(.speed).filter { $0 <= tester.ability.hertz } }

    private static let guide = [
        "In the Shortcuts app, tap + for a new shortcut.",
        "Add the action Get Network Details. Choose Wi-Fi, and RX Rate.",
        "Add Get Network Details once more, and choose RSSI.",
        "Add DuoLight’s action Tell DuoLight the Wi-Fi speed. Set Rate to the first result, and Signal to the second.",
        "Under Automation, tap +, choose App, then DuoLight, Is Opened and Run Immediately, and pick your shortcut.",
    ]

    private var wifi: some View {
        Section {
            if let speed = tester.speed {
                VStack(alignment: .leading, spacing: 4) {
                    Text(speed.summary).font(.title3.weight(.bold)).monospacedDigit()
                    let more = [speed.channel.map { "channel \($0)" }, speed.signal.map { "signal \($0) dBm" }].compactMap { $0 }
                    Text(([speed.date.formatted(.relative(presentation: .named))] + more).joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
                }
            } else { Text("Nothing was told yet. Set it up once in the Shortcuts app.") }
            ForEach(Array(Self.guide.enumerated()), id: \.offset) { i, words in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1).").font(.callout.weight(.semibold)).monospacedDigit()
                    Text(words).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                .id(Spot.guide(i)).listRowBackground(mark(.guide(i)))
            }
            button("Open Shortcuts", "arrow.up.forward.app", .open) { act(.open) }
        } header: { Label("Wi-Fi’s speed", systemImage: "wifi") } footer: {
            Text("DuoLight can’t read this itself. With the shortcut, it is told each time DuoLight opens, and says when a game starts on what seems to be a narrow channel.")
        }
    }

    private func button(_ words: String, _ symbol: String, _ one: Spot, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(words, systemImage: symbol) }.id(one).listRowBackground(mark(one))
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tester.doing).font(.footnote).foregroundStyle(.secondary)
            if let fraction = tester.fraction { ProgressView(value: fraction) } else { ProgressView() }
        }
    }

    @ViewBuilder private func problem(_ job: Tester.Job) -> some View {
        if let problem = tester.problem, problem.job == job { Text(problem.words).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    }

    // MARK: Controller

    private func mark(_ one: Spot) -> Color? { spot == one ? shade.button.opacity(0.45) : nil }

    private var hints: some View {
        HStack(spacing: 20) {
            HStack(spacing: 5) { Image(systemName: "arrow.up.and.down"); Text("Choose") }.font(.footnote.weight(.medium)).opacity(0.8)
            HStack(spacing: 5) { Image(systemName: "arrow.left.and.right"); Text("Change") }.font(.footnote.weight(.medium)).opacity(0.8)
            Hint(.accept, "Select")
            Hint(.back, tester.job == nil ? "Back" : "Stop")
        }
        .lineLimit(1).padding(.horizontal, 20).frame(height: 40).glassEffect().padding(.bottom, 8)
    }

    /// What a controller can get to, part by part.
    private var groups: [[Spot]] {
        var groups: [[Spot]] = []
        if tester.asked, tester.missing == nil {
            groups.append([.best] + (tester.card?.advice == nil ? [] : [.useBest]))
            var network: [Spot] = [.network] + shownSteps.indices.map { .step($0) }
            if tester.job != .network, let last, last.held > 0 { network += last.way == .wireless ? [.use, .useSlow] : [.use] }
            groups.append(network + earlier.indices.map { .earlier($0) })
            groups.append(rows.map { .knob($0) } + [.run] + (canFindMost ? [.most] : []) + tester.runs.indices.map { .result($0) })
        }
        groups.append(Self.guide.indices.map { .guide($0) } + [.open])
        return groups
    }

    /// Up and down choose, left and right change, and the shoulder buttons go from part to part. Back stops a test that runs.
    private func press(_ press: Press) {
        if press == .back { if tester.job != nil { tester.stop() } else { dismiss() }; return }
        let groups = groups, all = groups.flatMap { $0 }
        guard let place = spot, let i = all.firstIndex(of: place), let group = groups.firstIndex(where: { $0.contains(place) }) else { spot = all.first; return }
        switch press {
        case .up: spot = all[max(i - 1, 0)]
        case .down: spot = all[min(i + 1, all.count - 1)]
        case .previous: spot = groups[max(group - 1, 0)][0]
        case .next: spot = groups[min(group + 1, groups.count - 1)][0]
        case .left: if case .knob(let row) = place { change(row, by: -1) }
        case .right: if case .knob(let row) = place { change(row, by: 1) }
        case .accept: if case .knob(let row) = place { change(row, by: nil) } else { act(place) }
        default: break
        }
    }

    /// Without a step it is the next one, and after the last the first again.
    private func change(_ row: Row, by step: Int?) {
        guard tester.job == nil else { return }
        var now = wish
        func next<T: Equatable>(_ all: [T], _ value: inout T) {
            guard !all.isEmpty else { return }
            let i = all.firstIndex(of: value) ?? 0
            value = step.map { all[min(max(i + $0, 0), all.count - 1)] } ?? all[(i + 1) % all.count]
        }
        switch row {
        case .codec: next(tester.codecs, &now.codec)
        case .resolution: next(choices(.resolution).map(\.value), &now.resolution)
        case .height: next(numbers(.ownHeight), &now.ownHeight)
        case .speed: next(speeds, &now.fps)
        case .megabits: next(numbers(.megabits), &now.megabits)
        case .colour: next([false, true], &now.fullColour)
        case .hdr: next([false, true], &now.hdr)
        case .length: next([false, true], &now.long)
        }
        turned = now
    }

    private func act(_ one: Spot) {
        switch one {
        case .best: if tester.job == .best { tester.stop() } else { tester.findBest() }
        case .useBest: tester.useCard()
        case .network: if tester.job == .network { tester.stop() } else { tester.testNetwork() }
        case .use: if let last { tester.use(last) }
        case .useSlow: if let last { tester.useWhenSlow(last) }
        case .run: if tester.job == .decoder { tester.stop() } else { tester.run(wish) }
        case .most: tester.findMost(wish)
        case .open: if let url = URL(string: "shortcuts://") { openURL(url) }
        case .step, .earlier, .knob, .result, .guide: break
        }
    }
}
