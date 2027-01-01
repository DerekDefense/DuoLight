import DuoCore
import SwiftUI

/// The menu over a running game. It has two shapes: a panel at the side for fingers and a row at the bottom for a controller.
/// Whichever was used last decides, also while it is open.
struct MenuOverlay: View {
    let deck: Deck
    @AppStorage(FigureStyle.key) private var figures = FigureStyle.off
    @Environment(Player.self) private var player

    var body: some View {
        ZStack {
            // While two versions are compared, nothing lies over them.
            if deck.comparison != nil { CompareButtons(deck: deck).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 14).transition(.opacity) }
            else if deck.hand == .finger {
                HStack(alignment: .top, spacing: 12) {
                    // Never wider than what is left, or it would push the menu out at the other side.
                    ZStack { Color.clear.frame(height: 1); truth }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).allowsHitTesting(false)
                    TouchMenu(deck: deck)
                }
                .padding(12).transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                PadMenu(deck: deck).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { deck.padHeight = $0 - PadMenu.shade }
                    .frame(maxHeight: .infinity, alignment: .bottom).overlay(alignment: .top) { truth.padding(.top, 12) }
                    // A finger that comes down anywhere brings the panel for fingers.
                    .allowsHitTesting(false).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .foregroundStyle(.white)
        .animation(.smooth(duration: 0.25), value: deck.hand)
        .animation(.smooth(duration: 0.25), value: deck.comparison == nil)
    }

    /// The figures say it already where they are on.
    @ViewBuilder private var truth: some View { if figures == .off || player.sample { TruthStrip() } }
}

// MARK: For fingers

/// Everything in one place: what is changed most comes first, and the rest is below it.
struct TouchMenu: View {
    static let width: CGFloat = 344
    let deck: Deck
    @AppStorage(FigureStyle.key) private var figures = FigureStyle.off
    @AppStorage(FigureSize.key) private var figureSize = FigureSize.medium
    @Environment(Player.self) private var player
    @Environment(\.shade) private var shade

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if player.sample {
                        Text("This scene is built into the app. The bitrate, the codec and whatever else a PC does wait for a PC.").font(.footnote).foregroundStyle(.white.opacity(0.8)).padding(.horizontal, 6)
                    } else {
                        if let choice = player.slowChoice { button(choice.words, "wifi.exclamationmark") { player.actOnSlow() } }
                        HStack(spacing: 8) {
                            button("Steam menu", "sidebar.left") { deck.steam(.steam) }
                            button("Quick Access", "sidebar.right") { deck.steam(.quickAccess) }
                        }
                        button("Keyboard", "keyboard") { deck.type() }
                    }
                    ForEach(GameMenu.groups) { group in
                        if group.id != "main" {
                            let way = group.id == "stream" ? player.way : nil
                            Label(way.map { "\(group.name): \($0.name)" } ?? group.name, systemImage: way?.symbol ?? group.symbol).font(.headline).padding(.horizontal, 6).padding(.top, 14)
                        }
                        ForEach(group.knobs.filter { $0.isShown(in: player.setup) }) { info in
                            MenuRow(info: info, value: player.setup[info.knob], size: info.knob == .resolution || info.knob == .ownHeight ? player.sizeWords(player.setup, on: player.screen) : nil, note: player.why(info.knob), look: explained.contains(info.knob) ? player.look(info) : nil, way: info.knob.home == .way ? player.way : nil,
                                    back: player.back(info.knob).map { Back(words: info.text($0)) { player.forget(info.knob) } }, turn: turn(info))
                        }
                        if group.id == "main" {
                            if !deck.comparisons.isEmpty { button("See the difference", "rectangle.split.2x1") { deck.nextComparison() } }
                            if deck.isOwn { button("Use for every game", "square.stack") { deck.useEverywhere() } }
                        }
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.hidden)
            .onAppear { if let knob = Staging.knob { scroll.scrollTo(knob, anchor: .center) } } }
            VStack(spacing: 10) {
                if !player.sample {
                    pick("Figures", $figures, FigureStyle.allCases, \.name)
                    if figures != .off { pick("Size", $figureSize, FigureSize.allCases, \.name) }
                }
                button("Leave", "chevron.left") { player.stop() }
            }
            .padding(14)
        }
        .frame(width: Self.width)
        // Takes the touches that fall between its buttons. One that reached the game would close the menu.
        .contentShape(.rect(cornerRadius: 32)).onTapGesture {}
        .clipShape(.rect(cornerRadius: 32))
        .glassEffect(.regular, in: .rect(cornerRadius: 32))
    }

    private func pick<T: Hashable>(_ words: String, _ selection: Binding<T>, _ all: [T], _ name: KeyPath<T, String>) -> some View {
        HStack(spacing: 12) {
            Text(words).font(.subheadline.weight(.medium)).frame(width: 58, alignment: .leading)
            Picker(words, selection: selection) { ForEach(all, id: \.self) { Text($0[keyPath: name]) } }.pickerStyle(.segmented).labelsHidden()
        }
        .padding(.leading, 6)
    }

    /// What these do can't be seen on this screen, so it is said.
    private let explained: [Knob] = [.ownScreen, .forceHDR, .peak, .accurate]

    private func turn(_ info: KnobInfo) -> (Setting) -> Void { { player.set(info.knob, to: $0) } }

    private func button(_ words: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(words, systemImage: symbol).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(.white.opacity(0.14), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// Takes a change back, and says what is there without it.
struct Back: View {
    let words: String, act: () -> Void
    var body: some View {
        Button(action: act) { HStack(spacing: 7) { Image(systemName: "arrow.uturn.backward").accessibilityHidden(true); Text("Back to \(words)") }.font(.footnote.weight(.semibold)).padding(.vertical, 5).contentShape(.rect) }.buttonStyle(.borderless)
    }
}

/// One setting for a finger: a switch, a slider, or everything there is to choose from.
struct MenuRow: View {
    let info: KnobInfo, value: Setting
    /// The picture's size, beside the settings that make it.
    var size: String?
    let note: String?, look: String?
    /// For what is set for Wi-Fi and for a cable by itself: which of them this is.
    var way: Way?
    /// Only where the game has a value of its own.
    var back: Back?
    let turn: (Setting) -> Void
    @Environment(\.shade) private var shade

    private var name: some View {
        HStack(spacing: 6) {
            Text(info.name)
            if let size { Text(size).font(.footnote.monospacedDigit()).opacity(0.7).lineLimit(1) }
            if let way { Image(systemName: way.symbol).imageScale(.small).opacity(0.7).accessibilityLabel("for \(way.name)") }
        }
        .font(.subheadline.weight(.medium))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch info.range {
            case .flag:
                Toggle(isOn: Binding(get: { value == .flag(true) }, set: { turn(.flag($0)) })) { name }.tint(shade.button).frame(minHeight: 32)
            // Long names don't fit beside each other.
            case .choices(let all) where all.map(\.name.count).reduce(0, +) > 26:
                HStack {
                    name
                    Spacer(minLength: 8)
                    // A label of its own: the picker's breaks a name into two lines and cuts them off.
                    Menu {
                        Picker(info.name, selection: Binding(get: { value }, set: { if $0 != value { turn($0) } })) { ForEach(all, id: \.value) { Text($0.name).tag(Setting.choice($0.value)) } }.pickerStyle(.inline)
                    } label: {
                        HStack(spacing: 6) { Text(info.brief(value)); Image(systemName: "chevron.up.chevron.down").imageScale(.small) }
                            .font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().foregroundStyle(.white).frame(minHeight: 32).contentShape(.rect)
                    }
                    .accessibilityLabel(info.name).accessibilityValue(info.text(value))
                }.frame(minHeight: 32)
            default:
                HStack {
                    name
                    Spacer(minLength: 8)
                    if case .steps = info.range { Text(info.text(value)).font(.subheadline.weight(.semibold).monospacedDigit()).contentTransition(.numericText()) }
                }
                KnobControl(info: info, value: value, turn: turn)
            }
            if let note { Label(note, systemImage: "exclamationmark.circle.fill").font(.footnote.weight(.medium)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            else if let look { Text(look).font(.footnote).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true) }
            back.foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 18))
    }
}

// MARK: For a controller

/// One row at the bottom. Left and right choose, up and down change, and the shoulder buttons go on to the settings that are needed less.
struct PadMenu: View {
    /// How much of its height is only the shade above it.
    static let shade: CGFloat = 70
    let deck: Deck
    @AppStorage(FigureStyle.key) private var figures = FigureStyle.off
    @AppStorage(FigureSize.key) private var figureSize = FigureSize.medium
    @Environment(Player.self) private var player
    @Environment(Model.self) private var model
    @Environment(\.shade) private var shade

    var body: some View {
        VStack(spacing: 12) {
            // On glass, because the game can have any colour behind it.
            VStack(spacing: 8) {
                ViewThatFits(in: .horizontal) { groups(18).font(.subheadline); groups(12).font(.footnote); groups(9).font(.caption2) }
                explanation
            }
            .padding(.horizontal, 20).padding(.vertical, 12).glassEffect(.regular, in: .rect(cornerRadius: 26)).padding(.horizontal, 12)
            ViewThatFits(in: .horizontal) { row; ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) { row.padding(.horizontal, 16) }.scrollClipDisabled()
                    .onAppear { scroll.scrollTo(deck.spot, anchor: .center) }
                    .onChange(of: deck.spot) { _, now in withAnimation(.smooth(duration: 0.2)) { scroll.scrollTo(now, anchor: .center) } }
            } }
            ViewThatFits(in: .horizontal) { hints(3); hints(2); hints(1) }
        }
        .padding(.top, Self.shade).padding(.bottom, 14).frame(maxWidth: .infinity)
        .background { LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
        .animation(.smooth(duration: 0.18), value: deck.spot)
        .animation(.smooth(duration: 0.18), value: deck.group)
    }

    private func groups(_ spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Image(systemName: Hint.symbol(.previous, model.pads)).font(.title3)
            ForEach(Array(GameMenu.groups.enumerated()), id: \.element.id) { i, group in
                Text(group.name).fontWeight(i == deck.group ? .bold : .medium).opacity(i == deck.group ? 1 : 0.7)
            }
            Image(systemName: Hint.symbol(.next, model.pads)).font(.title3)
        }
        .lineLimit(1).fixedSize()
    }

    /// What to look for while turning it, or why the PC doesn't do it.
    @ViewBuilder private var explanation: some View {
        Group {
            if case .knob(let info) = deck.item {
                if let note = player.why(info.knob) { Label(note, systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                else if player.sample, !info.isLocal { Text("Waits for a PC. This sample always looks the same.") }
                else { Text(player.look(info)) }
            } else if deck.item == .figures { Text(figures.look) }
            else if deck.item == .figureSize { Text("How large the figures are, on every screen.") }
            else if deck.item == .slow { Text(player.slowChoice?.words ?? "") }
            else { Text(player.sample ? "Back to the home screen." : "Back to the home screen. The game keeps running on the PC.") }
        }
        .font(.footnote.weight(.medium)).multilineTextAlignment(.center).lineLimit(2).frame(maxWidth: 620)
    }

    private var row: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) { ForEach(Array(deck.items.enumerated()), id: \.offset) { i, item in cell(item, chosen: i == deck.spot).id(i) } }
        }
    }

    private func cell(_ item: Deck.Item, chosen: Bool) -> some View {
        let arrows = chosen && item != .leave && item != .slow
        return VStack(spacing: chosen ? 4 : 2) {
            if arrows { Image(systemName: "chevron.up").font(.footnote.weight(.bold)).opacity(can(item, 1) ? 1 : 0.3) }
            Group {
                switch item {
                case .knob(let info): Text(chosen ? info.brief(player.setup[info.knob]) : info.brief(player.setup[info.knob]).replacingOccurrences(of: " Mbps", with: ""))
                case .figures: Text(figures.name)
                case .figureSize: Text(figureSize.name)
                case .leave: Image(systemName: "house")
                case .slow: Text(slow(chosen))
                }
            }
            .font(chosen ? .title2.bold().width(.expanded) : .subheadline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
            HStack(spacing: 3) {
                Text(name(item)).lineLimit(1).minimumScaleFactor(0.7)
                if case .knob(let info) = item, info.knob.home == .way { Image(systemName: player.way.symbol).imageScale(.small).opacity(0.7) }
                if case .knob(let info) = item, player.why(info.knob) != nil { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
            }
            .font(.caption.weight(.medium)).opacity(0.9)
            if arrows { Image(systemName: "chevron.down").font(.footnote.weight(.bold)).opacity(can(item, -1) ? 1 : 0.3) }
        }
        .padding(.horizontal, 8).frame(width: chosen ? 176 : 88, height: chosen ? 116 : 62)
        .glassEffect(chosen ? .regular.tint(shade.button.opacity(0.85)) : .regular, in: .rect(cornerRadius: chosen ? 26 : 20))
    }

    private func name(_ item: Deck.Item) -> String { switch item { case .knob(let info): info.short; case .figures: "Figures"; case .figureSize: "Size"; case .leave: "Leave"; case .slow: "Slow Wi-Fi" } }
    /// The bitrate to use, or to go back to.
    private func slow(_ chosen: Bool) -> String {
        switch player.slowChoice {
        case .use(let megabits): chosen ? "Use \(megabits)" : "\(megabits)"
        case .back(_, let megabits): chosen ? "Back to \(megabits)" : "\(megabits)"
        case nil: ""
        }
    }
    private func can(_ item: Deck.Item, _ step: Int) -> Bool {
        switch item {
        case .knob(let info): info.stepped(player.setup[info.knob], by: step) != nil
        case .figures: figures.stepped(by: step) != nil
        case .figureSize: figureSize.stepped(by: step) != nil
        case .leave, .slow: false
        }
    }

    /// As many as there is room for.
    private func hints(_ much: Int) -> some View {
        HStack(spacing: 20) {
            hint("arrow.left.and.right", "Choose")
            if deck.item == .leave { hint(Hint.symbol(.accept, model.pads), "Leave") } else if deck.item == .slow { hint(Hint.symbol(.accept, model.pads), "Use it") } else { hint("arrow.up.and.down", "Change") }
            if much > 2, !deck.comparisons.isEmpty { hint(Hint.symbol(.first, model.pads), "See the difference") }
            if much > 2, deck.isOwn { hint(Hint.symbol(.second, model.pads), "Use for every game") }
            if much > 1, !player.sample { MiddleHints() }
            if !player.sample { HStack(spacing: 6) { Image(systemName: Hint.middle(model.pads).left); Text("+"); hint(Hint.middle(model.pads).right, "Hold: Leave") }.font(.footnote.weight(.semibold)) }
            hint(Hint.symbol(.back, model.pads), player.sample ? "Leave" : "Back to the game")
        }
        .fixedSize()
    }
}

@MainActor private func hint(_ symbol: String, _ words: String) -> some View {
    HStack(spacing: 6) { Image(systemName: symbol); Text(words) }.font(.footnote.weight(.semibold)).lineLimit(1)
}

/// What the two small buttons in the middle do when they are held, with this controller's own symbols.
struct MiddleHints: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    var body: some View {
        let symbols = Hint.middle(model.pads)
        if player.setup.flag(.holdForSteam) {
            hint(symbols.left, "Hold: Steam menu")
            hint(symbols.right, "Hold: Quick Access")
        }
    }
}

/// Shown for a few seconds when a game starts, the first few times that somebody plays with a controller.
struct ComboHint: View {
    @Environment(Model.self) private var model
    var body: some View {
        // In two lines where one is wider than the screen.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { menu; MiddleHints() }.fixedSize().padding(.horizontal, 20).frame(height: 44).glassEffect()
            VStack(spacing: 8) { menu; HStack(spacing: 20) { MiddleHints() } }.lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 20).padding(.vertical, 10).glassEffect(.regular, in: .rect(cornerRadius: 22))
        }
        .foregroundStyle(.white)
    }
    private var menu: some View {
        let symbols = Hint.middle(model.pads)
        return HStack(spacing: 6) { Image(systemName: symbols.left); Text("+"); Image(systemName: symbols.right); Text("Menu, hold to leave") }.font(.footnote.weight(.semibold))
    }
}

/// Shown for a few seconds when the screen is set for HDR, so that nobody wonders what happened to it.
struct LightNote: View {
    var body: some View {
        Label("DuoLight sets the screen to the right brightness for HDR. Yours comes back when you leave.", systemImage: "sun.max")
            .font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true).foregroundStyle(.white).padding(.horizontal, 20).padding(.vertical, 12).glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

/// Shown for a few seconds when the game went over from Wi-Fi to a cable, or back.
struct WayNote: View {
    let words: String, way: Way
    var body: some View { Label(words, systemImage: way.symbol).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.white).padding(.horizontal, 20).frame(height: 44).glassEffect() }
}

/// While two versions of the picture lie side by side.
struct CompareButtons: View {
    let deck: Deck
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                button("Next", .first, "rectangle.split.2x1") { deck.nextComparison() }
                // It can still be turned, up and down.
                Text(deck.info.name + "  " + deck.info.text(player.setup[deck.info.knob])).contentTransition(.numericText()).padding(.horizontal, 14).frame(height: 44).glassEffect()
                button("Done", .back, "checkmark") { deck.compare(nil) }
            }
            .font(.footnote.weight(.semibold)).lineLimit(1)
        }
    }
    private func button(_ words: String, _ press: Press, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack(spacing: 6) { Image(systemName: deck.hand == .finger ? symbol : Hint.symbol(press, model.pads)); Text(words) }.padding(.horizontal, 14).frame(height: 44) }
            .buttonStyle(.plain).glassEffect(.regular.interactive())
    }
}
