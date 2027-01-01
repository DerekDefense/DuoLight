import DuoCore
import Observation
import simd
import SwiftUI

/// What is being turned, and with what. On the lower half of a folded Duo there is room for the six dials. Over the game, and with a
/// big display, it is a menu (GameMenu.swift).
@MainActor @Observable
final class Deck {
    enum Page: String, CaseIterable { case tune = "Tune", lens = "Lens", touch = "Touchpad" }

    @ObservationIgnored weak var player: Player?
    @ObservationIgnored weak var pads: Controllers?
    private(set) var open = false
    /// What was used last decides how the menu over the game looks.
    enum Hand { case finger, pad }
    private(set) var hand = Hand.pad
    /// Both middle buttons are down, and the game will be left if they stay so.
    private(set) var isLeaving = false
    /// The system's keyboard is up, typing on the PC.
    var typing = false
    /// The controller's combinations are being shown.
    var showsCombos = false
    /// How much of the screen the controller's menu takes, for what makes room for it.
    var padHeight: CGFloat = 0
    /// The dials, which look the same for both.
    @ObservationIgnored var hasDials = false
    /// A place in the menu: one of `GameMenu.groups`, and what is chosen in it.
    private(set) var group = 0
    private(set) var spot = 0
    enum Item: Equatable {
        case knob(KnobInfo), figures, figureSize, leave
        /// What can be done about a slow Wi-Fi, while there is something.
        case slow
        static func == (a: Item, b: Item) -> Bool {
            switch (a, b) { case (.knob(let a), .knob(let b)): a.knob == b.knob; case (.figures, .figures), (.figureSize, .figureSize), (.leave, .leave), (.slow, .slow): true; default: false }
        }
    }
    var items: [Item] {
        let knobs = shown(GameMenu.groups[group].knobs).map(Item.knob)
        let first: [Item] = player?.slowChoice == nil ? [] : [.slow]
        // Their size is of use only where they are on.
        let last: [Item] = player?.sample == true ? [.leave] : figures == .off ? [.figures, .leave] : [.figures, .figureSize, .leave]
        return group > 0 ? knobs : first + knobs + last
    }
    var item: Item { items[min(spot, items.count - 1)] }
    var dial = 0
    /// The finer knobs of the dial, when they are out.
    var knob: Int?
    var page = Page.tune
    private(set) var comparison: Comparison?
    private(set) var line: Float = 0.5
    private(set) var zoom: Float = 1
    @ObservationIgnored private var centre = SIMD2<Float>(0.5, 0.5)
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var glide: Task<Void, Never>?
    @ObservationIgnored private var stick = (SIMD2<Float>.zero, SIMD2<Float>.zero, Float(0))

    var current: Dial { Dials.all[dial] }
    /// Those that mean something as things are set.
    func shown(_ knobs: [KnobInfo]) -> [KnobInfo] { player.map { player in knobs.filter { $0.isShown(in: player.setup) } } ?? knobs }
    var info: KnobInfo {
        if hasDials { return shown(current.knobs)[min(knob ?? 0, shown(current.knobs).count - 1)] }
        if case .knob(let info) = item { return info }
        return GameMenu.groups[0].knobs[0]
    }

    func show(_ hand: Hand = .pad) {
        guard !open else { return }
        open = true; knob = nil; group = 0; spot = start
        self.hand = hand
        Log.shared.add("Menu open")
        takePads()
        ticker = Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)); self?.tick() } }
    }

    /// Where a group is entered. An offer for a slow Wi-Fi is under the thumb at once, and the way back from it is not.
    private var start: Int { if group == 0, case .back = player?.slowChoice { 1 } else { 0 } }

    /// The entry for a slow Wi-Fi came or went at the front of the row, and what was chosen stays chosen.
    func slowTile(_ there: Bool) { if open, group == 0 { spot = there ? spot + 1 : max(0, spot - 1) } }

    /// The controller belongs to the menu while it is open, whatever opened it. What is held at that moment was meant for the game.
    func takePads() {
        stick = (.zero, .zero, 0)
        pads?.give(toInterface: { [weak self] in self?.press($0) }, onceLetGo: true)
        pads?.sticks = { [weak self] left, right, zoom in self?.stick = (left, right, zoom) }
    }

    func use(_ hand: Hand) {
        self.hand = hand
        // The row may have got shorter meanwhile.
        spot = min(spot, items.count - 1)
    }

    /// The menu that a controller uses is there, so both middle buttons are for closing it, and not for bringing it.
    var isOpenForPad: Bool { open && (hand == .pad || hasDials) }

    /// Both middle buttons together: the menu for controllers, back to the game, or home.
    func both(_ act: BothMiddleButtons.Act) {
        isLeaving = act == .open || act == .hold
        switch act {
        case .open: if open { use(.pad) } else { show(.pad) }
        case .close: if player?.sample == true { player?.stop() } else { close() }
        case .leave: player?.stop()
        case .hold, .stay: break
        }
    }

    func steam(_ menu: SteamMenu) { close(); pads?.open(menu) }
    func type() { close(); typing = true }
    /// The game's page is gone. The next game starts with nothing open.
    func leaveScreen() { close(); isLeaving = false; typing = false; showsCombos = false }

    func close() {
        guard open else { return }
        open = false
        Log.shared.add("Menu closed")
        ticker?.cancel()
        pads?.sticks = nil
        compare(nil)
        glide?.cancel()
        zoom = 1; centre = [0.5, 0.5]
        draw()
        pads?.give(toInterface: nil)
    }

    private func press(_ press: Press) {
        guard !hasDials else { return turnDials(press) }
        // Picking up the controller changes the menu's shape and nothing else. Back goes back all the same.
        if hand == .finger, press != .back { use(.pad); if comparison == nil { return } }
        switch press {
        case .left: if comparison != nil { move(line: line - 0.05) } else { spot = (spot + items.count - 1) % items.count }
        case .right: if comparison != nil { move(line: line + 0.05) } else { spot = (spot + 1) % items.count }
        case .up: change(1)
        case .down: change(-1)
        case .accept:
            switch item {
            case .knob(let info): if case .flag = info.range { flip() } else if case .choices(let all) = info.range { player?.set(info.knob, to: info.stepped(player!.setup[info.knob], by: 1) ?? .choice(all[0].value)) }
            case .figures: figures = figures.stepped(by: 1) ?? .off
            case .figureSize: figureSize = figureSize.stepped(by: 1) ?? .small
            case .leave: player?.stop()
            case .slow: player?.actOnSlow()
            }
        case .back: if comparison != nil { compare(nil) } else if player?.sample == true { player?.stop() } else { close() }
        case .first: nextComparison()
        case .second: useEverywhere()
        case .previous, .next: group = (group + (press == .next ? 1 : GameMenu.groups.count - 1)) % GameMenu.groups.count; spot = start
        case .tune: if player?.sample == true { player?.stop() } else { close() }
        case .home: break
        }
    }
    private func change(_ step: Int) {
        switch item {
        case .knob: turn(step)
        case .figures: figures = figures.stepped(by: step) ?? figures
        case .figureSize: figureSize = figureSize.stepped(by: step) ?? figureSize
        case .leave, .slow: break
        }
    }
    /// The same as in the views.
    private var figures: FigureStyle { get { .saved } set { UserDefaults.standard.set(newValue.rawValue, forKey: FigureStyle.key) } }
    private var figureSize: FigureSize { get { .saved } set { UserDefaults.standard.set(newValue.rawValue, forKey: FigureSize.key) } }

    private func turnDials(_ press: Press) {
        switch press {
        case .left: if comparison != nil { move(line: line - 0.05) } else { move(-1) }
        case .right: if comparison != nil { move(line: line + 0.05) } else { move(1) }
        case .up: turn(1)
        case .down: turn(-1)
        case .accept: if knob == nil { knob = 0 } else if case .flag = info.range { flip() }
        case .back: if comparison != nil { compare(nil) } else if knob != nil { knob = nil } else if player?.sample == true { player?.stop() } else { close() }
        case .first: nextComparison()
        case .second: useEverywhere()
        case .previous, .next:
            let all = Page.allCases, i = all.firstIndex(of: page)!
            page = all[(i + (press == .next ? 1 : all.count - 1)) % all.count]
        case .tune: if player?.sample == true { player?.stop() } else { close() }
        case .home: break
        }
    }

    private func move(_ step: Int) {
        if let knob { self.knob = (knob + step).clamped(to: 0...shown(current.knobs).count - 1) } else { dial = (dial + step + Dials.all.count) % Dials.all.count }
    }
    func turn(_ step: Int) {
        guard let player, let next = info.stepped(player.setup[info.knob], by: step) else { return }
        player.set(info.knob, to: next)
    }
    private func flip() { if let player, case .flag(let on) = player.setup[info.knob] { player.set(info.knob, to: .flag(!on)) } }

    // MARK: Seeing the difference

    /// What can honestly be compared now. The two imitations need the better picture to be really arriving.
    var comparisons: [Comparison] {
        guard let player else { return [] }
        var all: [Comparison] = []
        if player.pictures.before != nil { all.append(.before) }
        if player.figures.picture?.fullColour == true { all.append(.halfColour) }
        if player.figures.picture?.hdr == true { all.append(.ordinaryRange) }
        // On the colour dial the colour ones come first.
        if info.knob == .fullColour || Dials.all.first(where: { $0.knobs.contains { $0.knob == info.knob } })?.id == "colour" { all = all.filter { $0 != .before } + all.filter { $0 == .before } }
        return all
    }
    func nextComparison() {
        let all = comparisons
        guard let now = comparison, let i = all.firstIndex(of: now) else { compare(all.first); return }
        compare(i + 1 < all.count ? all[i + 1] : nil)
    }
    /// Shows it, and glides to the place in the picture where it shows most. The triggers go closer or back out.
    func compare(_ what: Comparison?) {
        comparison = what
        if what != nil { line = 0.5 }
        draw()
        glide?.cancel()
        let picture = player?.pictures.latest
        glide = Task { [weak self] in
            var goal: (zoom: Float, centre: SIMD2<Float>) = (1, [0.5, 0.5])
            if let what {
                guard let spot = await Task.detached(operation: { picture?.spot(for: what) }).value else { return }
                goal = (4, spot)
            }
            guard let self, !Task.isCancelled else { return }
            let from = (zoom: self.zoom, centre: self.centre)
            guard from.zoom != goal.zoom || from.centre != goal.centre else { return }
            for step in 1...36 {
                try? await Task.sleep(for: .milliseconds(16))
                if Task.isCancelled { return }
                let t = Float(step) / 36, ease = t * t * (3 - 2 * t)
                self.zoom = from.zoom * pow(goal.zoom / from.zoom, ease)
                self.centre = from.centre + (goal.centre - from.centre) * ease
                self.draw()
            }
        }
    }

    var sides: (String, String) {
        switch comparison {
        case .halfColour: ("As if 4:2:0", "4:4:4, as sent")
        case .ordinaryRange: ("As if SDR", "HDR, as sent")
        case .before: ("Before", "Now")
        case nil: ("", "")
        }
    }

    func move(line: Float) { self.line = line.clamped(to: 0...1); draw() }

    private func tick() {
        let (_, right, pull) = stick
        guard right != .zero || abs(pull) > 0.05 else { return }
        glide?.cancel()
        if abs(pull) > 0.05 { zoom = (zoom * (1 + pull * 0.03)).clamped(to: 1...8) }
        if zoom > 1, right != .zero { centre = simd_clamp(centre + SIMD2(right.x, -right.y) * 0.012 / zoom, SIMD2(0, 0), SIMD2(1, 1)) }
        else if comparison != nil { line = (line + right.x * 0.012).clamped(to: 0...1) }
        draw()
    }
    func pinch(_ factor: Float) { glide?.cancel(); zoom = factor.clamped(to: 1...8); draw() }

    private func draw() {
        guard let player else { return }
        var d = player.drawing.now
        d.comparison = comparison; d.line = line; d.zoom = zoom; d.centre = centre
        player.drawing.now = d
    }

    // MARK: Keeping

    var isOwn: Bool { guard let player, let game = player.gameKey else { return false }; return player.setups.hasOwn(game, at: player.place) }
    func useEverywhere() { if let player, let game = player.gameKey, isOwn { player.setups.useEverywhere(at: player.place, from: game) } }

    func stage(_ name: String?) {
        guard let name else { return }
        if Staging.words.contains("touch") { show(.finger) }
        if Staging.words.contains("pad") { show(.pad) }
        if let knob = Staging.knob, let place = GameMenu.groups.firstIndex(where: { $0.knobs.contains { $0.knob == knob } }) {
            group = place; spot = shown(GameMenu.groups[place].knobs).firstIndex { $0.knob == knob } ?? 0
        }
        if Staging.words.first == "leave" { both(.open) }
        if name == "play" { close() }
        if name == "tune" { use(.finger) }     // a simulator says that it has a controller
        if name == "tunepad" { use(.pad); spot = 1 }
        if name == "compare" { spot = 4; Task { try? await Task.sleep(for: .seconds(3)); compare(.halfColour) } }
        if name == "table" { show(); page = .lens }
        if name == "tabletune" { show(); page = .tune; dial = 3 }
        if name == "tv-menu" { show(.pad) }
        if name == "display-menu" { show(.finger) }
        if name == "display-keyboard" { typing = true }
    }
}

// MARK: The dials

struct DialRow: View {
    let deck: Deck
    var large = false, rows = 1
    @Environment(Player.self) private var player
    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 10) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: large ? 14 : 10) {
                        let each = Dials.all.count / rows
                        ForEach(row * each..<(row + 1) * each, id: \.self) { i in face(i) }
                    }
                }
            }
        }
        .frame(maxWidth: large ? .infinity : 760)
    }
    private func face(_ i: Int) -> some View {
        let dial = Dials.all[i]
        return DialFace(name: dial.name, symbol: dial.symbol, info: dial.main, value: player.setup[dial.main.knob], actual: actual(dial.main.knob), focused: i == deck.dial, large: large) {
            deck.dial = i
        } turn: { player.set(dial.main.knob, to: $0) } more: { deck.dial = i; deck.knob = 0 }
    }
    /// A warning mark where what arrives isn't what was asked for.
    private func actual(_ knob: Knob) -> Bool { player.why(knob) == nil }
}

struct KnobRow: View {
    let deck: Deck
    var large = false
    @Environment(Player.self) private var player
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 14) {
                    HStack(spacing: large ? 14 : 10) {
                        Button { deck.knob = nil } label: { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 44, height: large ? 150 : 108) }
                            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22)).accessibilityLabel("Back to all dials")
                        ForEach(Array(deck.shown(deck.current.knobs).enumerated()), id: \.element.id) { i, info in
                            DialFace(name: info.name, symbol: nil, info: info, value: player.setup[info.knob], actual: player.why(info.knob) == nil, focused: i == deck.knob, large: large) {
                                deck.knob = i
                            } turn: { player.set(info.knob, to: $0) }
                            .frame(width: large ? 150 : 118).id(i)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize).scrollClipDisabled()
            .frame(maxWidth: large ? .infinity : 860)
            .onChange(of: deck.knob) { _, now in withAnimation(.smooth) { scroll.scrollTo(now, anchor: .center) } }
        }
    }
}

/// One dial: an arc that fills, the value, and its name. Drag up and down or sideways to turn it.
struct DialFace: View {
    let name: String, symbol: String?, info: KnobInfo, value: Setting, actual: Bool, focused: Bool, large: Bool
    let choose: () -> Void, turn: (Setting) -> Void
    /// What a touch does. Otherwise it chooses the dial, and turns a switch over.
    var more: (() -> Void)? = nil
    @State private var grabbed: Double?
    @Environment(\.shade) private var shade

    var body: some View {
        let position = info.position(value)
        VStack(spacing: large ? 10 : 6) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(.white.opacity(0.18), style: .init(lineWidth: large ? 7 : 5, lineCap: .round)).rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: max(0.001, 0.75 * position)).stroke(actual ? AnyShapeStyle(.white) : AnyShapeStyle(.orange), style: .init(lineWidth: large ? 7 : 5, lineCap: .round)).rotationEffect(.degrees(135))
                VStack(spacing: 0) {
                    if let symbol { Image(systemName: symbol).font(large ? .title2 : .body).frame(height: large ? 28 : 20) }
                    Text(short).font(.system(size: large ? 17 : 13, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.55).contentTransition(.numericText())
                }
                .padding(.horizontal, 8)
            }
            .frame(width: large ? 92 : 64, height: large ? 92 : 64)
            HStack(spacing: 3) {
                Text(name).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.75)
                if !actual { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
            }
            .font(large ? .subheadline.weight(.medium) : .caption2.weight(.medium)).frame(height: large ? 36 : 26)
        }
        .foregroundStyle(.white)
        .padding(.vertical, large ? 12 : 8).padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .contentShape(.rect(cornerRadius: 22))
        .glassEffect(focused ? .regular.tint(shade.button.opacity(0.75)).interactive() : .regular.interactive(), in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(focused ? 0.9 : 0), lineWidth: 2) }
        .animation(.smooth(duration: 0.18), value: position)
        .gesture(DragGesture(minimumDistance: 4).onChanged { drag in
            choose()
            let from = grabbed ?? position
            grabbed = from
            let next = info.value(at: from + Double(drag.translation.width - drag.translation.height) / 220)
            if next != value { turn(next) }
        }.onEnded { _ in grabbed = nil })
        .simultaneousGesture(TapGesture().onEnded {
            if let more { more() } else { choose(); if case .flag(let on) = value { turn(.flag(!on)) } }
        })
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(info.text(value))
        .accessibilityAdjustableAction { if let next = info.stepped(value, by: $0 == .increment ? 1 : -1) { turn(next) } }
    }
    private var short: String { info.brief(value).replacingOccurrences(of: " Mbps", with: "") }
}

/// A knob for fingers: a slider, or everything there is to choose from.
struct KnobControl: View {
    let info: KnobInfo, value: Setting, turn: (Setting) -> Void
    var body: some View {
        switch info.range {
        case .flag: picker([(Setting.flag(false), "Off"), (Setting.flag(true), "On")])
        case .choices(let all): picker(all.map { (Setting.choice($0.value), $0.name) })
        case .steps(let all, _):
            HStack(spacing: 12) {
                step(-1, "minus")
                Slider(value: Binding(get: { info.position(value) }, set: { let next = info.value(at: $0); if next != value { turn(next) } }),
                       in: 0...1, step: 1 / Double(max(all.count - 1, 1))) { Text(info.name) }
                step(1, "plus")
            }
        }
    }
    private func picker(_ all: [(Setting, String)]) -> some View {
        Picker(info.name, selection: Binding(get: { value }, set: { if $0 != value { turn($0) } })) { ForEach(all, id: \.0) { Text($0.1).tag($0.0) } }
            .pickerStyle(.segmented).labelsHidden()
    }
    private func step(_ by: Int, _ symbol: String) -> some View {
        Button { if let next = info.stepped(value, by: by) { turn(next) } } label: { Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 44, height: 36).contentShape(.rect) }
            .buttonStyle(.plain).disabled(info.stepped(value, by: by) == nil).accessibilityHidden(true)
    }
}

/// What to look for, and beside it the figure that this dial moves.
struct Advice: View {
    let deck: Deck
    var wide = false
    @Environment(Player.self) private var player
    var body: some View {
        let info = deck.info, note = player.why(info.knob)
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(info.name).font(.headline)
                    if info.knob.home == .way { Image(systemName: player.way.symbol).imageScale(.small).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("for \(player.way.name)") }
                    Text(info.text(player.setup[info.knob])).font(.headline.monospacedDigit()).foregroundStyle(.white.opacity(0.7)).contentTransition(.numericText())
                    if case .reconnect = info.effect, !player.sample { Image(systemName: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.white.opacity(0.6)).accessibilityLabel("Reconnects for a second") }
                }
                Text(player.sample && !isLocal(info) ? "Waits for a PC. This sample always looks the same." : player.look(info)).font(.footnote).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                if let note { Label(note, systemImage: "exclamationmark.circle.fill").font(.footnote.weight(.medium)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                if let before = player.back(info.knob) { Back(words: info.text(before)) { player.forget(info.knob) }.foregroundStyle(.white.opacity(0.85)) }
            }
            Spacer(minLength: 0)
            if let figure = figure(info.knob) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(figure.0).font(.system(size: 26, weight: .bold).monospacedDigit().width(.expanded)).contentTransition(.numericText())
                    Text(figure.1).font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.7))
                }.fixedSize()
            }
        }
        .foregroundStyle(.white).padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: wide ? .infinity : 760, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
    private func isLocal(_ info: KnobInfo) -> Bool { if case .atOnce = info.effect { true } else { false } }

    private func figure(_ knob: Knob) -> (String, String)? {
        let f = player.figures
        switch knob {
        case .megabits, .codec: return (String(format: "%.0f", f.megabits), "Mbps arriving")
        case .protection: return ("\(f.lostFrames)", f.repaired > 0 ? "frames lost, \(f.repaired) pieces repaired" : "frames lost")
        case .resolution, .ownHeight, .fit, .upscale, .sharpen: return f.picture.map { ("\($0.width)×\($0.height)", "arriving") }
        case .speed: return (String(format: "%.0f", f.shownFPS), "frames shown a second")
        case .pacing: return (String(format: "%.1f", f.unevenness), "ms uneven")
        case .hdr: return f.picture.map { ($0.hdr ? "HDR" : "SDR", "arriving") }
        case .peak: return player.plan?.peak.map { ("\($0)", "nits at most") }
        case .fullColour: return f.picture.map { ($0.fullColour ? "4:4:4" : "4:2:0", "arriving") }
        case .tenBit: return f.picture.map { ("\($0.bits)-bit", "arriving") }
        case .speakers: return f.channels > 0 ? (f.channels == 8 ? "7.1" : f.channels == 6 ? "5.1" : "2.0", player.sound.way.rawValue.lowercased()) : nil
        default: return nil
        }
    }
}

struct DeckHints: View {
    let deck: Deck
    @Environment(Player.self) private var player
    @Environment(Model.self) private var model
    var body: some View {
        GlassEffectContainer(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { doing; steam; Spacer(minLength: 0); leaving }
                VStack(alignment: .leading, spacing: 10) { HStack(spacing: 10) { doing; Spacer(minLength: 0) }; HStack(spacing: 10) { steam; Spacer(minLength: 0); leaving } }
            }
        }
    }
    @ViewBuilder private var doing: some View {
        if let choice = player.slowChoice, deck.comparison == nil { chip(choice.words, nil, "wifi.exclamationmark") { player.actOnSlow() } }
        if !deck.comparisons.isEmpty { chip(deck.comparison == nil ? "See the difference" : "Next", .first, "rectangle.split.2x1") { deck.nextComparison() } }
        if deck.isOwn, deck.comparison == nil { chip("Use for every game", .second, "square.stack") { deck.useEverywhere() } }
        // The dial can still be turned, up and down.
        if deck.comparison != nil {
            Text(deck.info.name + "  " + deck.info.text(player.setup[deck.info.knob])).contentTransition(.numericText())
                .font(.footnote.weight(.semibold)).lineLimit(1).fixedSize().foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 14).frame(height: 44).glassEffect()
        }
    }
    /// SteamOS's own menus, for controllers and hands without its two buttons.
    @ViewBuilder private var steam: some View {
        if deck.comparison == nil, !player.sample {
            chip("Steam menu", nil, "sidebar.left") { deck.steam(.steam) }
            chip("Quick Access", nil, "sidebar.right") { deck.steam(.quickAccess) }
        }
    }
    @ViewBuilder private var leaving: some View {
        if deck.comparison != nil { chip("Dials", .back, "checkmark") { deck.compare(nil) } }
        else if player.sample { chip("Leave", .back, "xmark") { player.stop() } }
        else {
            chip("Leave", nil, "chevron.left") { player.stop() }
            if deck.open { chip("Back to the game", .back, "checkmark") { deck.close() } }
        }
    }
    private func chip(_ words: String, _ press: Press?, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { Image(systemName: press.map { model.pads.connected.isEmpty ? symbol : Hint.symbol($0, model.pads) } ?? symbol); Text(words).lineLimit(1).fixedSize() }
                .font(.footnote.weight(.semibold)).padding(.horizontal, 14).frame(height: 44)
        }
        .buttonStyle(.plain).foregroundStyle(.white).glassEffect(.regular.interactive())
    }
}

/// What is really arriving and really shown, in one line. Orange means it isn't what was asked for.
struct TruthStrip: View {
    @Environment(Player.self) private var player
    var body: some View {
        let f = player.figures, plan = player.plan
        ViewThatFits(in: .horizontal) {
            strip(f, plan, .all)
            strip(f, plan, .most)
            strip(f, plan, .some)
            // Beside the menu for fingers on the Duo's outer screen. What is orange here has its words in the menu as well.
            strip(f, plan, .few)
        }
        .foregroundStyle(.white)
    }

    private enum Length: Int { case few, some, most, all }
    private func strip(_ f: Figures.Reading, _ plan: Plan?, _ length: Length) -> some View {
        let some = length.rawValue >= Length.some.rawValue, most = length.rawValue >= Length.most.rawValue, all = length == .all
        return HStack(spacing: 0) {
            if let p = f.picture {
                if most { item("\(p.width)×\(p.height)", ok: plan.map { $0.size == Size(p.width, p.height) } ?? true) }
                item("\(Int(f.shownFPS.rounded())) fps", ok: plan.map { f.shownFPS > Double($0.fps) * 0.93 } ?? true)
                if some { item(p.hdr ? "HDR" : "SDR", ok: player.why(.hdr) == nil) }
                if all { item("\(p.bits)-bit \(p.fullColour ? "4:4:4" : "4:2:0")", ok: player.why(.fullColour) == nil) }
                if some { item(f.codec?.name ?? "", ok: player.why(.codec) == nil) }
                item("\(Int(f.megabits.rounded())) Mbps", ok: !player.poor)
                if !player.sample { item(String(format: "%.0f ms", f.total), ok: true) }
                if all, f.lostFrames > 0 { item("\(f.lostFrames) lost", ok: false) }
            } else { item("Waiting for the first picture", ok: true) }
        }
        .font(.footnote.weight(.semibold).monospacedDigit()).padding(.horizontal, 8).frame(height: 36).glassEffect().fixedSize()
    }
    private func item(_ words: String, ok: Bool) -> some View { Text(words).foregroundStyle(ok ? .white : .orange).padding(.horizontal, 8) }
}

// MARK: The lower half

struct LowerDeck: View {
    @Bindable var deck: Deck
    @Environment(Player.self) private var player
    @Environment(Model.self) private var model

    var body: some View { GeometryReader { space in content(space.size) }.background(Color(white: 0.05)) }

    private func content(_ size: CGSize) -> some View {
        // An iPad has room for large dials; half of a Duo takes six small ones, or three and three when it is held like a book.
        let large = size.width > 780, rows = size.width < 560 ? 2 : 1
        return VStack(spacing: 14) {
            HStack {
                Picker("Page", selection: $deck.page) { ForEach(Deck.Page.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).frame(maxWidth: 340)
                Spacer()
                if !model.pads.connected.isEmpty, !deck.open { Label("Both small middle buttons: use the controller here", systemImage: "gamecontroller").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            switch deck.page {
            case .tune:
                TruthStrip()
                // With room to spare, a part of the game stays in view while you turn the dials.
                let roomy = size.height > 780
                if roomy { LensPad() } else { Spacer(minLength: 0) }
                Advice(deck: deck, wide: large)
                if deck.knob != nil { KnobRow(deck: deck, large: large) } else { DialRow(deck: deck, large: large, rows: rows) }
                if !roomy { Spacer(minLength: 0) }
                DeckHints(deck: deck)
            case .lens: LensPad()
            case .touch: TouchPad()
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .sensoryFeedback(.selection, trigger: deck.dial)
    }
}

/// A part of the game, large and live: a map, a health bar, small text. Drag to move, pinch to size.
struct LensPad: View {
    @Environment(Player.self) private var player
    @State private var area = SIMD4<Float>(0, 0, 0.33, 0.33)
    @State private var from: SIMD4<Float>?
    @State private var hint = true

    var body: some View {
        GeometryReader { space in
            GameSurfaceView(role: .lens, pictures: player.pictures, drawing: player.drawing)
                .clipShape(.rect(cornerRadius: 26))
                .overlay(alignment: .bottomLeading) { if hint { Label("Drag to look around, pinch to size", systemImage: "hand.draw").font(.caption.weight(.medium)).padding(.horizontal, 14).frame(height: 34).glassEffect().padding(14).transition(.opacity) } }
                .animation(.smooth, value: hint)
                .task { try? await Task.sleep(for: .seconds(4)); hint = false }
                .contentShape(.rect)
                .gesture(DragGesture().onChanged { drag in
                    let start = from ?? area
                    from = start
                    area.x = (start.x - Float(drag.translation.width / space.size.width) * start.z).clamped(to: 0...1 - start.z)
                    area.y = (start.y - Float(drag.translation.height / space.size.height) * start.w).clamped(to: 0...1 - start.w)
                    show(space.size)
                }.onEnded { _ in done() })
                .simultaneousGesture(MagnifyGesture().onChanged { pinch in
                    let start = from ?? area
                    from = start
                    area.z = (start.z / Float(pinch.magnification)).clamped(to: 0.08...1)
                    show(space.size)
                }.onEnded { _ in done() })
                .onAppear { area = player.lens; show(space.size) }
                .onChange(of: space.size) { show(space.size) }
        }
    }
    private func done() { from = nil; player.lens = area }
    /// Keeps the lens the shape of its window, so nothing is stretched.
    private func show(_ window: CGSize) {
        let picture = player.pictures.latest?.facts, shape = Float((picture?.width).map(Double.init) ?? 1.42) / Float((picture?.height).map(Double.init) ?? 1)
        area.w = min(1, area.z * shape * Float(window.height / max(window.width, 1)))
        area.x = area.x.clamped(to: 0...1 - area.z); area.y = area.y.clamped(to: 0...1 - area.w)
        var d = player.drawing.now
        d.lens = area
        player.drawing.now = d
    }
}

/// The PC's mouse, for launchers and menus that need one.
struct TouchPad: View {
    @State private var last: CGSize?
    var body: some View {
        VStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 26).fill(.white.opacity(0.06))
                .overlay { Label("Move the PC’s pointer. Tap to click.", systemImage: "cursorarrow").font(.callout).foregroundStyle(.secondary) }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
                    let before = last ?? .zero
                    GameInput.moveMouse(Int((drag.translation.width - before.width) * 1.8), Int((drag.translation.height - before.height) * 1.8))
                    last = drag.translation
                }.onEnded { _ in last = nil })
                .simultaneousGesture(TapGesture().onEnded { click(right: false) })
            HStack(spacing: 12) {
                Button { click(right: false) } label: { Text("Click").frame(maxWidth: .infinity) }
                Button { click(right: true) } label: { Text("Right click").frame(maxWidth: .infinity) }
            }.buttonStyle(.glass).controlSize(.large)
        }
    }
    private func click(right: Bool) { GameInput.click(true, right: right); DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { GameInput.click(false, right: right) } }
}
