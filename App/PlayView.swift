import DuoCore
import SwiftUI

/// The game, and everything that can lie over or under it.
struct PlayView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    @State private var asked = Date.distantPast
    /// How often the controller's combinations were shown.
    @AppStorage("combosShown") private var combosShown = 0

    /// Half folded, the game takes one half and the controls the other.
    private var onTable: Bool { model.hinge == .half || Staging.onTable }

    private var hasDials: Bool { onTable && !model.bigDisplay }
    private var deck: Deck { model.deck }

    var body: some View {
        Group {
            if model.bigDisplay { DisplayPage(deck: deck) }
            else if Staging.isTV {
                // For a picture without a display: what it shows, as large as fits. At the top left, where the figures expect their screen.
                GeometryReader { space in
                    let width = min(space.size.width, space.size.height * 16 / 9)
                    BigDisplayView().frame(width: width, height: width * 9 / 16)
                }.ignoresSafeArea()
            }
            else if Staging.onTable {
                // For a picture from a folded simulator: the inner screen's own size, drawn smaller.
                GeometryReader { space in
                    Folded { stage(.table) } lower: { LowerDeck(deck: deck) }.frame(width: 669, height: 951)
                        .scaleEffect(min(space.size.width / 669, space.size.height / 951)).position(x: space.size.width / 2, y: space.size.height / 2)
                }.ignoresSafeArea()
            }
            else if onTable { Folded { stage(.table) } lower: { LowerDeck(deck: deck) } }
            else {
                stage(model.isOnDisplay ? .display : UIDevice.current.userInterfaceIdiom == .pad ? .iPad : model.hinge == .closed ? .outer : .inner)
                    .contentShape(.rect)
                    // Behind the menu, so that only a tap beside it comes here.
                    .onTapGesture {
                        if deck.typing { deck.typing = false }
                        else if !deck.open { deck.show(.finger) } else if deck.comparison != nil {} else if deck.hand == .pad { deck.use(.finger) } else if !player.sample { deck.close() }
                    }
                    .modifier(OverGame(deck: deck))
                    // The picture stays where it is when the keyboard comes.
                    .ignoresSafeArea(.keyboard)
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 10) {
                if hasDials, let words = player.wayNote { WayNote(words: words, way: player.way).allowsHitTesting(false).transition(.opacity) }
                if hasDials, let offer = player.slowNote { SlowNote(offer: offer, onDials: true).transition(.opacity) }
            }
            .padding(.top, 18).animation(.smooth(duration: 0.28), value: player.wayNote).animation(.smooth(duration: 0.28), value: player.slowNote)
        }
        .background(.black)
        .animation(.smooth(duration: 0.28), value: deck.open)
        .background { if deck.typing { KeyboardCatcher { deck.typing = false }.frame(width: 1, height: 1) } }
        .onChange(of: player.phase == .playing) { _, playing in if !playing { deck.typing = false } }
        .onAppear {
            let deck = model.deck
            deck.hasDials = hasDials
            model.pads.onBoth = { [deck] in deck.both($0) }
            model.pads.menuIsOpen = { [deck] in deck.isOpenForPad }
            model.pads.onSteam = { [deck] in deck.steam($0) }
            if player.sample { deck.show(model.pads.connected.isEmpty ? .finger : .pad) }
            deck.stage(Staging.name)
        }
        .onDisappear { model.pads.onBoth = nil; model.pads.menuIsOpen = nil; model.pads.onSteam = nil; deck.leaveScreen() }
        .onChange(of: hasDials) { deck.hasDials = hasDials }
        .task(id: player.phase == .playing) {
            if Staging.isOn { deck.showsCombos = Staging.words.contains("hint"); return }
            guard player.phase == .playing, !player.sample, !hasDials, !model.pads.connected.isEmpty, combosShown < 5 else { return }
            combosShown += 1
            withAnimation { deck.showsCombos = true }
            try? await Task.sleep(for: .seconds(7))
            withAnimation { deck.showsCombos = false }
        }
        .onChange(of: question) { asked = Date() }
        .onChange(of: failure != nil || question != nil || isStarting, initial: true) { _, stuck in if stuck { model.pads.give(toInterface: answer) } else if deck.open { deck.takePads() } else { model.pads.give(toInterface: nil) } }
        .overlay { GameStatus(actions: true) }
        .overlay { if deck.isLeaving, !model.bigDisplay { LeaveRing().transition(.opacity) } }
        .animation(.smooth(duration: 0.15), value: deck.isLeaving)
    }

    private func stage(_ screen: Screen) -> some View { GameOnScreen(screen: screen, deck: deck).ignoresSafeArea() }

    private var failure: String? { if case .failed(let why) = player.phase { why } else { nil } }

    private var isStarting: Bool { if case .starting = player.phase { true } else { false } }

    private var question: RunningGame? { if case .asking(let other) = player.phase { other } else { nil } }

    private func answer(_ press: Press) {
        switch press {
        // The question can come in the middle of a game. A press that was meant for the game is no answer to it.
        case .accept: if failure != nil { player.tryAgain() } else if question != nil, Date().timeIntervalSince(asked) > 1 { player.closeAndPlay() }
        case .back: model.goHome()
        default: break
        }
    }
}

extension Model {
    /// Home, where the running game comes first.
    func goHome() {
        player.stop()
        for pc in pcs { check(pc) }
    }
}

/// What there is to say while there is no game to show: starting, holding on, out of reach, or another game in the way.
struct GameStatus: View {
    /// A big display says it, and the device has the buttons.
    let actions: Bool
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        switch player.phase {
        case .starting(let words):
            VStack(spacing: 22) {
                Text(player.game?.name ?? "").font(.system(size: 40, weight: .bold).width(.expanded))
                HStack(spacing: 12) { ProgressView().tint(.white); Text(words).contentTransition(.opacity) }.font(.title3).foregroundStyle(.white.opacity(0.8))
                if actions { SmallButton("Cancel", .back) { player.stop() }.padding(.top, 8) }
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).ignoresSafeArea()
        case .holding(let words):
            HStack(spacing: 10) { ProgressView().tint(.white); Text(words); if actions { Button("Leave") { model.goHome() }.fontWeight(.bold).padding(.leading, 8) } }.font(.callout.weight(.medium)).foregroundStyle(.white)
                .buttonStyle(.plain).padding(.horizontal, 18).frame(height: 44).glassEffect().padding(.top, 18).frame(maxHeight: .infinity, alignment: .top)
        case .failed(let why):
            VStack(alignment: .leading, spacing: 16) {
                Text("The game is out of reach").font(.title.bold().width(.expanded))
                Text(why).font(.title3).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                if actions {
                    HStack(spacing: 14) {
                        BigButton("Try again", "arrow.clockwise") { player.tryAgain() }
                        SmallButton("Leave", .back) { player.stop() }
                        ShareLink(item: Diagnosis.report(model)) { Text("Report") }.buttonStyle(.glass).controlSize(.large)
                    }
                }
            }
            .foregroundStyle(.white).padding(30).frame(maxWidth: 560).glassEffect(.regular, in: .rect(cornerRadius: 34)).padding(24)
        case .asking(let other):
            let ask = other.question(on: player.pcName, next: true)
            VStack(alignment: .leading, spacing: 16) {
                Text(ask.title).font(.title.bold().width(.expanded)).fixedSize(horizontal: false, vertical: true)
                Text(ask.words).font(.title3).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                if actions {
                    HStack(spacing: 14) {
                        BigButton(ask.yes, "play.fill") { player.closeAndPlay() }
                        SmallButton(ask.no, .back) { model.goHome() }
                    }
                }
            }
            .foregroundStyle(.white).padding(30).frame(maxWidth: 560).glassEffect(.regular, in: .rect(cornerRadius: 34)).padding(24)
        default: EmptyView()
        }
    }
}

/// Everything that lies over the game, the same on this device and on a big display: the menu, the short notes and the figures.
struct OverGame: ViewModifier {
    let deck: Deck
    /// Only on a big display, which has no fingers on it: how much larger than on an iPad everything is.
    var big: CGFloat?
    @Environment(Player.self) private var player

    /// The display only ever has the controller's row. The menu for fingers, and the buttons for comparing, are on the device.
    private var hasMenu: Bool { deck.open && (big == nil || deck.hand == .pad && deck.comparison == nil) }

    func body(content: Content) -> some View {
        content
            .overlay { if hasMenu { Enlarged(by: big) { MenuOverlay(deck: deck) }.transition(.opacity) } }
            .overlay(alignment: .bottom) {
                if big == nil { notes } else if !hasMenu, player.wayNote != nil || player.slowNote != nil || player.light.isNew || deck.showsCombos {
                    Enlarged(by: big) { notes.frame(maxHeight: .infinity, alignment: .bottom) }
                }
            }
            // Beside the panel for fingers and above the row for a controller. Between two versions of the picture nothing lies over them.
            .overlay(alignment: .top) {
                if player.phase == .playing, !player.sample, deck.comparison == nil {
                    PlayingFigures(big: big).padding(12 * (big ?? 1))
                        .padding(.trailing, big == nil && deck.open && deck.hand == .finger ? TouchMenu.width + 12 : 0)
                        .padding(.bottom, deck.isOpenForPad ? deck.padHeight * (big ?? 1) : 0)
                        // They are drawn anew for each place, so they go there in one step.
                        .transaction { $0.animation = nil }
                }
            }
    }

    private var notes: some View {
        VStack(spacing: 10) {
            if !hasMenu, let words = player.wayNote { WayNote(words: words, way: player.way).allowsHitTesting(false).transition(.opacity) }
            if !hasMenu, let offer = player.slowNote { SlowNote(offer: offer, onDisplay: big != nil).transition(.opacity) }
            if !hasMenu, player.light.isNew { LightNote().allowsHitTesting(false).transition(.opacity) }
            if !hasMenu, deck.showsCombos { ComboHint().allowsHitTesting(false).transition(.opacity) }
        }
        .padding(.horizontal, 12).padding(.bottom, 24).animation(.smooth(duration: 0.28), value: player.light.isNew).animation(.smooth(duration: 0.28), value: player.wayNote)
        .animation(.smooth(duration: 0.28), value: player.slowNote)
    }
}

/// Lays something out on a smaller sheet and makes that as large as the room there is. Nil leaves it as it is.
struct Enlarged<Content: View>: View {
    let by: CGFloat?
    @ViewBuilder let content: Content

    var body: some View {
        if let by {
            GeometryReader { space in
                content.frame(width: space.size.width / by, height: space.size.height / by).scaleEffect(by).frame(width: space.size.width, height: space.size.height)
            }
        } else { content }
    }
}

/// Puts two views either side of the fold, whichever way the device is held.
struct Folded<Upper: View, Lower: View>: View {
    @ViewBuilder let upper: Upper
    @ViewBuilder let lower: Lower

    var body: some View {
        GeometryReader { space in
            let whole = CGRect(origin: .zero, size: space.size)
            let fold = space.reservedRegions(kind: .division, options: .includeInactive).first?.frame
                ?? CGRect(x: 0, y: whole.midY, width: whole.width, height: 0)
            let across = fold.width >= fold.height
            let first = across ? CGRect(x: 0, y: 0, width: whole.width, height: fold.minY) : CGRect(x: 0, y: 0, width: fold.minX, height: whole.height)
            let second = across ? CGRect(x: 0, y: fold.maxY, width: whole.width, height: whole.height - fold.maxY) : CGRect(x: fold.maxX, y: 0, width: whole.width - fold.maxX, height: whole.height)
            upper.frame(width: first.width, height: first.height).position(x: first.midX, y: first.midY)
            lower.frame(width: second.width, height: second.height).position(x: second.midX, y: second.midY)
        }
        .ignoresSafeArea()
    }
}

/// The game's picture on one screen. It tells the player where it is, so the right setup is used.
struct GameOnScreen: View {
    let screen: Screen
    var deck: Deck?
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        let model = model
        GameSurfaceView(pictures: player.pictures, drawing: player.drawing, name: screen.name, fold: model.hinge) { surface in
            guard let screen = surface.window?.windowScene?.screen else { return }
            let pixels = surface.pixels, hertz = Staging.isOn ? 120 : screen.maximumFramesPerSecond, headroom = Double(screen.potentialEDRHeadroom)
            let scale = surface.pixelsPerPoint
            let panel = self.screen != .display && model.hinge != nil ? AboutView.panel(screen) : nil
            Task { @MainActor [weak surface] in
                // The last word of a view that is going away, as when the game moves to a display, comes too late to count.
                guard surface?.window?.windowScene?.screen === screen, Staging.isOn || (self.screen == .display) == (model.bigDisplay || model.isOnDisplay) else { return }
                if self.screen != .display { player.light.panel = screen } else { player.bigScreen = screen }
                if player.drawnScale != scale { player.drawnScale = scale }
                player.shown(on: self.screen, pixels: pixels, hertz: hertz, headroom: headroom, panel: panel)
            }
        }
        .id(screen)
        .overlay { if let deck, deck.comparison != nil { CompareLine(deck: deck) } }
    }
}

/// The line between two versions of the picture, with a name on each side.
struct CompareLine: View {
    let deck: Deck
    @State private var pinched: Float?
    var body: some View {
        GeometryReader { space in
            let x = space.size.width * CGFloat(deck.line)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(.white).frame(width: 2).shadow(color: .black.opacity(0.6), radius: 4).position(x: x, y: space.size.height / 2)
                Image(systemName: "arrow.left.and.right").font(.headline).foregroundStyle(.white).frame(width: 48, height: 48).glassEffect(.regular.interactive()).position(x: x, y: space.size.height * 0.45)
                tag(deck.sides.0).position(x: max(x / 2, 90), y: 86)
                tag(deck.sides.1).position(x: min(x + (space.size.width - x) / 2, space.size.width - 90), y: 86)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { deck.move(line: Float($0.location.x / space.size.width)) })
            .simultaneousGesture(MagnifyGesture().onChanged { pinch in
                let from = pinched ?? deck.zoom
                pinched = from
                deck.pinch(from * Float(pinch.magnification))
            }.onEnded { _ in pinched = nil })
        }
    }
    private func tag(_ words: String) -> some View {
        Text(words).font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: 34).glassEffect().fixedSize()
    }
}
