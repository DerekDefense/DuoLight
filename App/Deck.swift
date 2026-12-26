import DuoCore
import Observation
import simd
import SwiftUI

/// The six dials and what is being done with them. Works the same with a controller and a finger, over the game,
/// on the lower half of a folded Duo, and on the iPad under a big display.
@MainActor @Observable
final class Deck {
    enum Page: String, CaseIterable { case tune = "Tune", lens = "Lens", touch = "Touchpad" }

    @ObservationIgnored weak var player: Player?
    @ObservationIgnored weak var pads: Controllers?
    private(set) var open = false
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
    var info: KnobInfo { current.knobs[knob ?? 0] }

    func show() {
        guard !open else { return }
        open = true; knob = nil
        pads?.give(toInterface: { [weak self] in self?.press($0) })
        pads?.sticks = { [weak self] left, right, zoom in self?.stick = (left, right, zoom) }
        ticker = Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)); self?.tick() } }
    }

    func close() {
        guard open else { return }
        open = false
        ticker?.cancel()
        pads?.sticks = nil
        compare(nil)
        glide?.cancel()
        zoom = 1; centre = [0.5, 0.5]
        draw()
        pads?.give(toInterface: nil)
    }

    private func press(_ press: Press) {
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
        if let knob { self.knob = (knob + step).clamped(to: 0...current.knobs.count - 1) } else { dial = (dial + step + Dials.all.count) % Dials.all.count }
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
        if current.id == "colour" { all = all.filter { $0 != .before } + all.filter { $0 == .before } }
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

    var isOwn: Bool { guard let player, let game = player.gameKey else { return false }; return player.setups.hasOwn(game, on: player.screen) }
    func useEverywhere() { if let player, let game = player.gameKey, isOwn { player.setups.useEverywhere(on: player.screen, from: game) } }
    func startOver() { if let player, let game = player.gameKey { player.setups.forget(game, on: player.screen); player.applyAgain() } }

    func stage(_ name: String?) {
        guard let name else { return }
        if name == "play" { close() }
        if name == "compare" { dial = 3; knob = 1; Task { try? await Task.sleep(for: .seconds(3)); compare(.halfColour) } }
        if name == "table" { show(); page = .lens }
        if name == "tabletune" || name == "display" { show(); page = .tune; dial = 3 }
    }
}

// MARK: Over the game

struct DeckOverlay: View {
    let deck: Deck
    @Environment(Player.self) private var player

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            // While two versions are compared, nothing lies over them.
            if deck.comparison == nil {
                Group {
                    Advice(deck: deck)
                    if deck.knob != nil { KnobRow(deck: deck) } else { DialRow(deck: deck) }
                }.transition(.opacity.combined(with: .offset(y: 40)))
            }
            DeckHints(deck: deck)
        }
        .animation(.smooth(duration: 0.3), value: deck.comparison == nil)
        .padding(.horizontal, 16).padding(.vertical, 14)
        // In the middle of the picture, whatever side the camera is on.
        .overlay(alignment: .top) { TruthStrip().padding(.top, 14).frame(maxWidth: .infinity).ignoresSafeArea(edges: .horizontal) }
        .frame(maxWidth: .infinity)
        // Makes the words readable. Not while colours are being judged.
        .background { if deck.comparison == nil { LinearGradient(colors: [.black.opacity(0.35), .clear, .clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false).transition(.opacity) } }
    }
}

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
                        ForEach(Array(deck.current.knobs.enumerated()), id: \.element.id) { i, info in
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
            if focused { if let more { more() } else if case .flag(let on) = value { turn(.flag(!on)) } } else { choose() }
        })
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(info.text(value))
        .accessibilityAdjustableAction { if let next = info.stepped(value, by: $0 == .increment ? 1 : -1) { turn(next) } }
    }
    private var short: String { info.text(value).replacingOccurrences(of: " Mbps", with: "") }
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
                    Text(info.text(player.setup[info.knob])).font(.headline.monospacedDigit()).foregroundStyle(.white.opacity(0.7)).contentTransition(.numericText())
                    if case .reconnect = info.effect, !player.sample { Image(systemName: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.white.opacity(0.6)).accessibilityLabel("Reconnects for a second") }
                }
                Text(player.sample && !isLocal(info) ? "Waits for a PC. This sample always looks the same." : info.look).font(.footnote).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                if let note { Label(note, systemImage: "exclamationmark.circle.fill").font(.footnote.weight(.medium)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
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
        case .sharpness, .fit, .upscale, .sharpen: return f.picture.map { ("\($0.width)×\($0.height)", "arriving") }
        case .speed: return (String(format: "%.0f", f.shownFPS), "frames shown a second")
        case .pacing: return (String(format: "%.1f", f.unevenness), "ms uneven")
        case .hdr: return f.picture.map { ($0.hdr ? "HDR" : "SDR", "arriving") }
        case .fullColour: return f.picture.map { ($0.fullColour ? "4:4:4" : "4:2:0", "arriving") }
        case .tenBit: return f.picture.map { ("\($0.bits)-bit", "arriving") }
        case .speakers: return f.channels > 0 ? (f.channels == 8 ? "7.1" : f.channels == 6 ? "5.1" : "2.0", player.sound.way.rawValue.lowercased()) : nil
        default: return nil
        }
    }
}

struct DeckHints: View {
    let deck: Deck
    var wide = false
    @Environment(Player.self) private var player
    @Environment(Model.self) private var model
    var body: some View {
        GlassEffectContainer(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { doing; Spacer(minLength: 0); leaving }
                VStack(alignment: .leading, spacing: 10) { HStack(spacing: 10) { doing }; HStack(spacing: 10) { Spacer(minLength: 0); leaving } }
            }
        }
        .frame(maxWidth: wide ? .infinity : 760)
    }
    @ViewBuilder private var doing: some View {
        if !deck.comparisons.isEmpty { chip(deck.comparison == nil ? "See the difference" : "Next", .first, "rectangle.split.2x1") { deck.nextComparison() } }
        if deck.isOwn, deck.comparison == nil { chip("Use for every game", .second, "square.stack") { deck.useEverywhere() } }
        // The dial can still be turned, up and down.
        if deck.comparison != nil {
            Text(deck.info.name + "  " + deck.info.text(player.setup[deck.info.knob])).contentTransition(.numericText())
                .font(.footnote.weight(.semibold)).lineLimit(1).fixedSize().foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 14).frame(height: 44).glassEffect()
        }
    }
    @ViewBuilder private var leaving: some View {
        if deck.comparison != nil { chip("Dials", .back, "checkmark") { deck.compare(nil) } }
        else if player.sample { chip("Leave", .back, "xmark") { player.stop() } }
        else {
            chip("Leave", nil, "chevron.left") { player.stop() }
            chip("Done", .back, "checkmark") { deck.close() }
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
            strip(f, plan, all: true)
            strip(f, plan, all: false)
        }
        .foregroundStyle(.white)
    }

    private func strip(_ f: Figures.Reading, _ plan: Plan?, all: Bool) -> some View {
        HStack(spacing: 0) {
            if let p = f.picture {
                item("\(p.width)×\(p.height)", ok: plan.map { $0.size == Size(p.width, p.height) } ?? true)
                item("\(Int(f.shownFPS.rounded())) fps", ok: plan.map { f.shownFPS > Double($0.fps) * 0.93 } ?? true)
                item(p.hdr ? "HDR" : "SDR", ok: player.why(.hdr) == nil)
                if all { item("\(p.bits)-bit \(p.fullColour ? "4:4:4" : "4:2:0")", ok: player.why(.fullColour) == nil) }
                item(f.codec?.name ?? "", ok: player.why(.codec) == nil)
                item("\(Int(f.megabits.rounded())) Mbps", ok: !player.poor)
                if !player.sample { item(String(format: "%.0f ms", f.total), ok: true) }
                if all, f.lostFrames > 0 { item("\(f.lostFrames) lost", ok: false) }
            } else { item("Waiting for the first picture", ok: true) }
        }
        .font(.footnote.weight(.semibold).monospacedDigit()).padding(.horizontal, 8).frame(height: 36).glassEffect().fixedSize()
    }
    private func item(_ words: String, ok: Bool) -> some View { Text(words).foregroundStyle(ok ? .white : .orange).padding(.horizontal, 8) }
}

// MARK: The lower half, and the iPad under a big display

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
                if !model.pads.connected.isEmpty, !deck.open { Label("Both middle buttons: use the controller here", systemImage: "gamecontroller").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            switch deck.page {
            case .tune:
                TruthStrip()
                if model.bigDisplay { Breakdown() }
                // With room to spare, a part of the game stays in view while you turn the dials.
                let roomy = size.height > 780
                if roomy { LensPad() } else { Spacer(minLength: 0) }
                Advice(deck: deck, wide: large)
                if deck.knob != nil { KnobRow(deck: deck, large: large) } else { DialRow(deck: deck, large: large, rows: rows) }
                if !roomy { Spacer(minLength: 0) }
                DeckHints(deck: deck, wide: large)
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

/// Where each millisecond goes, from the PC's screen to this one.
struct Breakdown: View {
    @Environment(Player.self) private var player
    var body: some View {
        let f = player.figures
        let parts: [(String, Double?, Color)] = [("PC", f.pc, .blue), ("Wi-Fi", f.network, .teal), ("Gathering", f.gather, .mint), ("Decoding", f.decode, .yellow), ("Waiting for the screen", f.screen, .pink)]
        let whole = max(20, parts.reduce(0) { $0 + ($1.1 ?? 0) })     // the parts, not their rounded sum, or the bar runs over
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { _, ms, colour in RoundedRectangle(cornerRadius: 4).fill(colour.gradient).frame(width: max(2, (g.size.width - 8 - 10) * (ms ?? 0) / whole)) }
                }
            }.frame(height: 14)
            HStack(spacing: 16) {
                ForEach(parts, id: \.0) { name, ms, colour in HStack(spacing: 5) { Circle().fill(colour).frame(width: 7); Text(name + " " + (ms.map { String(format: "%.1f", $0) } ?? "not told")) } }
                Spacer()
                Text(String(format: "%.1f ms in all", f.total)).fontWeight(.semibold)
            }.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity)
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
