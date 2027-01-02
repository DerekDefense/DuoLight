import DuoCore
import SwiftUI

/// *Find the best settings*: one button, and then what to set.
struct TestView: View {
    let pc: PC?
    /// The page under this one. A controller's presses come here for as long as this one is up.
    let page: HomeView.Sheet
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shade) private var shade
    @State private var tester = Tester()
    @State private var spot: Spot?       // where a controller is
    @State private var under: ((Press) -> Void)?

    private enum Spot { case start, use }
    /// What a controller can get to.
    private var spots: [Spot] { !tester.asked || tester.missing != nil ? [] : tester.card?.advice == nil ? [.start] : [.start, .use] }

    var body: some View {
        List {
            if !tester.asked { Section { HStack(spacing: 10) { ProgressView(); Text("Asking the PC…") } } }
            else if let missing = tester.missing { Section { Text(missing) } }
            else { start; if let card = tester.card { result(card) } }
        }
        .onAppear { if Staging.words.first == "test" { tester.pose(Staging.words) } }
        .safeAreaInset(edge: .bottom) { if !model.pads.connected.isEmpty { hints } }
        .navigationTitle("Find the best settings").navigationBarTitleDisplayMode(.inline)
        .task(id: pc.flatMap { model.info($0) }) { await tester.look(at: pc) }
        .onAppear { if under == nil { under = model.pads.pages[page] }; model.pads.pages[page] = press }
        .onDisappear { tester.stop(); model.pads.pages[page] = under }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in tester.stop() }
    }

    private var start: some View {
        Section {
            Button { act(.start) } label: { Label(tester.isRunning ? "Stop" : tester.card == nil ? "Start" : "Start again", systemImage: tester.isRunning ? "stop.fill" : "wand.and.stars") }
                .listRowBackground(mark(.start))
            if tester.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tester.doing).font(.footnote).foregroundStyle(.secondary)
                    if let fraction = tester.fraction { ProgressView(value: fraction) } else { ProgressView() }
                }
            }
            if let problem = tester.problem { Text(problem).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        } footer: { Text("Tests the network and then this device, which takes a minute or two. Nothing is changed until you say so.") }
    }

    private func result(_ card: Tester.Card) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if let advice = card.advice { Text(verbatim: "\(card.way == .cable ? "By cable" : "By Wi-Fi"): \(advice.codec.name), \(advice.megabits) Mbps").font(.title3.weight(.bold)) }
                Text(card.words).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if card.advice != nil {
                Button { act(.use) } label: { Label(card.used ? "Set for every game" : "Use for \(card.way == .cable ? "cable" : "Wi-Fi")", systemImage: card.used ? "checkmark" : "square.and.arrow.down") }
                    .disabled(card.used).listRowBackground(mark(.use))
            }
        }
    }

    // MARK: Controller

    private func mark(_ one: Spot) -> Color? { spot == one ? shade.button.opacity(0.45) : nil }

    private var hints: some View {
        HStack(spacing: 20) {
            HStack(spacing: 5) { Image(systemName: "arrow.up.and.down"); Text("Choose") }.font(.footnote.weight(.medium)).opacity(0.8)
            Hint(.accept, "Select")
            Hint(.back, tester.isRunning ? "Stop" : "Back")
        }
        .lineLimit(1).padding(.horizontal, 20).frame(height: 40).glassEffect().padding(.bottom, 8)
    }

    /// Back stops a test that runs.
    private func press(_ press: Press) {
        switch press {
        case .back: if tester.isRunning { tester.stop() } else { dismiss() }
        case .up: spot = spots.first
        case .down: spot = spot == nil ? spots.first : spots.last
        case .accept: if let spot, spots.contains(spot) { act(spot) } else { spot = spots.first }
        default: break
        }
    }

    private func act(_ one: Spot) {
        switch one {
        case .start: if tester.isRunning { tester.stop() } else { tester.findBest() }
        case .use: tester.useCard()
        }
    }
}
