import DuoCore
import SwiftUI

/// Every knob without a game running. What is set here counts for every game, or for one. The page goes by what a setting goes by: the way to
/// the PC, then the screen, then what is the same everywhere.
struct SettingsView: View {
    /// The game that is in front on the home screen.
    let game: Game?
    /// The PC that is in front, which the best settings are looked for with.
    let pc: PC?
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var screen: DuoCore.Screen?
    @State private var way: Way?
    @State private var onlyThisGame = false
    /// What is asked about before it is reset. It stays while the question fades out.
    @State private var asked = Reset.everyGame
    @State private var asking = false
    @State private var spot: Spot?       // where a controller is
    @State private var showTest = false
    @AppStorage(FigureSize.key) private var figureSize = FigureSize.medium
    @Environment(\.shade) private var shade

    private enum Spot: Hashable { case test, game, way, screen, knob(Knob), figureSize, own(String), reset }
    private enum Reset: Equatable { case everyGame, game(String) }

    private var screens: [DuoCore.Screen] {
        if UIDevice.current.userInterfaceIdiom == .pad { return [.iPad, .display] }
        // An iPhone that doesn't fold counts as an open one.
        return model.hinge == nil ? [.inner, .display] : [.inner, .outer, .table, .display]
    }
    /// The page opens on the screen that a game would have now.
    private var place: Place {
        let here: DuoCore.Screen = model.hasDisplay ? .display : model.hinge == .closed ? .outer : screens[0]
        return Place(screen ?? here, way ?? player.way)
    }
    private var key: String? { onlyThisGame ? game?.name : nil }
    private var setup: Setup { player.setups.setup(at: place, game: key) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in list.onChange(of: spot) { withAnimation(.smooth(duration: 0.2)) { if let spot { scroll.scrollTo(spot, anchor: .center) } } } }
            .safeAreaInset(edge: .bottom) { if !model.pads.connected.isEmpty { hints } }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showTest) { TestView(pc: pc, page: .settings) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert(question.title, isPresented: $asking) {
                Button("Reset", role: .destructive) { reset() }
                Button("Cancel", role: .cancel) {}
            } message: { Text(question.words) }
        }
        .onAppear {
            model.pads.pages[.settings] = press
            if Staging.words.first == "test" { showTest = true }
            guard Staging.words.first?.hasPrefix("settings") == true else { return }
            if Staging.words.contains("cable") { way = .cable } else if Staging.words.contains("wifi") { way = .wireless }
            if Staging.words.contains("game"), let game {
                let cable = Place(screens[0], .cable)
                player.setups.set(.codec, to: .choice("pyrowave"), at: cable, game: nil); player.setups.set(.megabits, to: .number(800), at: cable, game: nil)
                for one in [game.name, "Night Harbour"] { player.setups.set(.megabits, to: .number(600), at: cable, game: one) }
                player.setups.set(.resolution, to: .choice("1440"), at: cable, game: game.name)
                onlyThisGame = !Staging.words.contains("every")
            }
            if let knob = Staging.words.lazy.compactMap({ Knob(rawValue: $0) }).first { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { spot = .knob(knob) } }
            if Staging.words.contains("figures") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { spot = .figureSize } }
            if Staging.words.contains("own"), let one = player.setups.own.first { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { spot = .own(one.game) } }
            if Staging.words.contains("reset"), let one = player.setups.own.first { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { ask(.game(one.game)) } }
            if Staging.name == "settingspad" { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { for one in [Press.down, .next, .next, .right, .down, .right] { model.pads.taker?(one) } } }
        }
    }

    private var list: some View {
        List {
            Section { Button { showTest = true } label: { Label("Find the best settings", systemImage: "wand.and.stars") }.id(Spot.test).listRowBackground(mark(.test)) }
            if let game { choice(of: game) }
            ForEach(SettingsPage.parts) { part in
                if part.home == .screen { screenPicker }
                ForEach(part.groups) { group in if part.home == .way { connection(group) } else { section(group) } }
            }
            figures
            if key == nil, !player.setups.own.isEmpty { theirOwn }
            Section { Button(key == nil ? "Reset to DuoLight’s Settings" : "Reset This Game", role: .destructive) { ask(whole) }.disabled(!isChanged).id(Spot.reset).listRowBackground(mark(.reset)) }
        }
    }

    private func choice(of game: Game) -> some View {
        Section {
            Picker("Settings for", selection: $onlyThisGame) { Text("Every game").tag(false); Text(game.name).tag(true) }.id(Spot.game).listRowBackground(mark(.game))
        } footer: {
            Text(onlyThisGame ? "What you change here belongs to this game. Everything else follows “Every game”." : "A game that was changed by itself keeps its own settings.")
        }
    }

    private func connection(_ group: KnobGroup) -> some View {
        Section {
            Picker("Connection", selection: Binding(get: { place.way }, set: { way = $0 })) { ForEach(Way.allCases, id: \.self) { Text($0.name) } }
                .pickerStyle(.segmented).id(Spot.way).listRowBackground(mark(.way))
            rows(group)
        } header: { Label(group.name, systemImage: place.way.symbol) } footer: {
            Text("You are \(player.byCable ? "connected by cable" : "on Wi-Fi") now. DuoLight changes over by itself when a cable is plugged in or pulled, also in the middle of a game.")
        }
    }

    private var figures: some View {
        Section {
            Picker("Size", selection: $figureSize) { ForEach(FigureSize.allCases, id: \.self) { Text($0.name) } }.id(Spot.figureSize).listRowBackground(mark(.figureSize))
        } header: { Label("Figures", systemImage: "chart.bar") } footer: { Text("The figures over a game, on every screen and in every game.") }
    }

    private var screenPicker: some View {
        Section {
            Picker("Screen", selection: Binding(get: { place.screen }, set: { screen = $0 })) { ForEach(screens, id: \.self) { Text(name($0)) } }.id(Spot.screen).listRowBackground(mark(.screen))
        } footer: { Text(model.hasDisplay ? "Games have the big display while it’s connected. The other screens can be set up here all the same." : model.hinge == nil ? "Each screen has its own picture and sound." : "The outer screen and half folded follow the inner screen until something is changed for them.") }
    }

    private func section(_ group: KnobGroup) -> some View { Section { rows(group) } header: { Label(group.name, systemImage: group.symbol) } }
    private func rows(_ group: KnobGroup) -> some View { ForEach(group.knobs.filter { $0.isShown(in: setup) }) { row($0).id(Spot.knob($0.knob)).listRowBackground(mark(.knob($0.knob))) } }

    private var theirOwn: some View {
        Section {
            ForEach(player.setups.own, id: \.game) { one in
                Button { ask(.game(one.game)) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(one.game).foregroundStyle(Color.primary)
                            Text(one.count == 1 ? "1 setting of its own" : "\(one.count) settings of its own").font(.footnote).foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.uturn.backward").accessibilityLabel("Reset")
                    }
                }
                .id(Spot.own(one.game)).listRowBackground(mark(.own(one.game)))
            }
        } header: { Label("Games with their own settings", systemImage: "square.stack") }
    }

    private func name(_ screen: DuoCore.Screen) -> String { screen == .inner && model.hinge == nil ? "iPhone" : screen.name }

    // MARK: Going back

    private var whole: Reset { key.map { .game($0) } ?? .everyGame }
    private var isChanged: Bool { key.map { name in player.setups.own.contains { $0.game == name } } ?? player.setups.hasOwn }
    private var question: (title: String, words: String) {
        if case .game(let name) = asked { return ("Reset \(name)?", "Its own settings are removed, for every connection and screen. It then follows “Every game”.") }
        return ("Reset the settings for every game?", "Every connection and screen goes back to DuoLight’s own settings. Games keep the settings that are theirs alone.")
    }
    private func ask(_ what: Reset) { asked = what; asking = true }
    private func reset() {
        switch asked {
        case .everyGame: player.setups.forgetEveryGame()
        case .game(let name): player.setups.forget(name)
        }
        asking = false
    }
    /// What a setting goes back to if it was changed here, for every game or for this one.
    private func back(_ info: KnobInfo) -> Setting? {
        guard player.setups.source(of: info.knob, at: place, game: key) == (key == nil ? .everyGame : .game) else { return nil }
        var without = player.setups
        without.forget(info.knob, at: place, game: key)
        return without.setup(at: place, game: key)[info.knob]
    }

    // MARK: Controller

    private func mark(_ one: Spot) -> Color? { spot == one ? shade.button.opacity(0.45) : nil }

    private var isAtReset: Bool { if case .own = spot { true } else { spot == .reset } }

    private var hints: some View {
        HStack(spacing: 20) {
            if asking { Hint(.accept, "Reset"); Hint(.back, "Cancel") }
            else {
                HStack(spacing: 5) { Image(systemName: "arrow.up.and.down"); Text("Choose") }.font(.footnote.weight(.medium)).opacity(0.8)
                HStack(spacing: 5) { Image(systemName: "arrow.left.and.right"); Text("Change") }.font(.footnote.weight(.medium)).opacity(0.8)
                if case .knob(let knob) = spot, let value = back(Dials.info(knob)) { Hint(.first, "Back to \(Dials.info(knob).text(value))") }
                if isAtReset { Hint(.accept, "Reset") }
                Hint(.back, "Done")
            }
        }
        .lineLimit(1).padding(.horizontal, 20).frame(height: 40).glassEffect().padding(.bottom, 8)
    }

    /// Up and down choose, left and right change, and the shoulder buttons go from group to group.
    private func press(_ press: Press) {
        if asking {
            if press == .accept { reset(); if case .own = spot { spot = .way } } else if press == .back { asking = false }
            return
        }
        var groups: [[Spot]] = game == nil ? [[.test]] : [[.test], [.game]]
        for part in SettingsPage.parts {
            if part.home == .screen { groups.append([.screen]) }
            for group in part.groups { groups.append((part.home == .way ? [.way] : []) + group.knobs.filter { $0.isShown(in: setup) }.map { .knob($0.knob) }) }
        }
        groups.append([.figureSize])
        if key == nil, !player.setups.own.isEmpty { groups.append(player.setups.own.map { .own($0.game) }) }
        if isChanged { groups.append([.reset]) }
        let all: [Spot] = groups.flatMap { $0 }
        guard let place = spot, let i = all.firstIndex(of: place), let group = groups.firstIndex(where: { $0.contains(place) }) else {
            if press == .back { dismiss() } else { spot = all[0] }
            return
        }
        switch press {
        case .up: spot = all[max(i - 1, 0)]
        case .down: spot = all[min(i + 1, all.count - 1)]
        case .previous: spot = groups[max(group - 1, 0)][0]
        case .next: spot = groups[min(group + 1, groups.count - 1)][0]
        case .left: change(place, by: -1)
        case .right: change(place, by: 1)
        case .accept: change(place, by: nil)
        case .first: if case .knob(let knob) = place, back(Dials.info(knob)) != nil { player.setups.forget(knob, at: self.place, game: key) }
        case .back: dismiss()
        default: break
        }
    }

    /// Without a step it is the next one, and after the last the first again. Only a slider stays where it is.
    private func change(_ spot: Spot, by step: Int?) {
        func next<T: Equatable>(_ all: [T], _ now: T) -> T {
            let i = all.firstIndex(of: now) ?? 0
            return step.map { all[min(max(i + $0, 0), all.count - 1)] } ?? all[(i + 1) % all.count]
        }
        switch spot {
        case .way: way = next(Way.allCases, place.way)
        case .screen: screen = next(screens, place.screen)
        case .test: if step == nil { showTest = true }
        case .figureSize: figureSize = next(FigureSize.allCases, figureSize)
        case .game: onlyThisGame = step.map { $0 > 0 } ?? !onlyThisGame
        case .own(let name): if step == nil { ask(.game(name)) }
        case .reset: if step == nil { ask(whole) }
        case .knob(let knob):
            let info = Dials.info(knob), value = value(info), now = value.wrappedValue
            if let next = info.stepped(now, by: step ?? 1) { value.wrappedValue = next; return }
            guard step == nil else { return }
            switch info.range {
            case .flag: value.wrappedValue = .flag(false)
            case .choices(let all): value.wrappedValue = .choice(all[0].value)
            case .steps: break
            }
        }
    }

    private func value(_ info: KnobInfo) -> Binding<Setting> {
        Binding(get: { setup[info.knob] }, set: { if setup[info.knob] != $0 { player.setups.set(info.knob, to: $0, at: place, game: key) } })
    }

    @ViewBuilder private func row(_ info: KnobInfo) -> some View {
        let value = value(info)
        VStack(alignment: .leading, spacing: 4) {
            switch info.range {
            case .flag: Toggle(info.name, isOn: Binding(get: { value.wrappedValue == .flag(true) }, set: { value.wrappedValue = .flag($0) }))
            case .choices(let all): Picker(info.name, selection: value) { ForEach(all, id: \.value) { Text($0.name).tag(Setting.choice($0.value)) } }
            case .steps(let all, _):
                LabeledContent(info.name) { Text(info.text(value.wrappedValue)).monospacedDigit() }
                Slider(value: Binding(get: { info.position(value.wrappedValue) }, set: { value.wrappedValue = info.value(at: $0) }), in: 0...1, step: 1 / Double(max(all.count - 1, 1))) { Text(info.name) }
            }
            // For those whose effect shows on the PC, or only in a game. The others are explained where they can be seen.
            if [.ownScreen, .forceHDR, .peak, .accurate].contains(info.knob) { Text(info.look).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if info.knob == .resolution || info.knob == .ownHeight, let size = player.sizeWords(setup, on: place.screen) { Text(size).font(.footnote.monospacedDigit()).foregroundStyle(.secondary) }
            if info.knob == .resolution, model.hinge != nil, place.screen != .display, player.setups.foldsAlike(by: place.way, game: key) {
                Text("A folded Duo gets the same picture.").font(.footnote).foregroundStyle(.secondary)
            }
            if let before = back(info) { Back(words: info.text(before)) { player.setups.forget(info.knob, at: place, game: key) } }
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}
