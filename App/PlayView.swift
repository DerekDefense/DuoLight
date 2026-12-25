import DuoCore
import SwiftUI

/// The game, and everything that can lie over or under it.
struct PlayView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    @State private var deck = Deck()
    @State private var touched = false
    @State private var hide: Task<Void, Never>?
    @State private var asked = Date.distantPast

    /// Half folded, the game takes one half and the controls the other.
    private var onTable: Bool { model.hinge == .half || Staging.onTable }

    var body: some View {
        Group {
            if model.bigDisplay {
                LowerDeck(deck: deck).ignoresSafeArea(.keyboard)
                    // For a picture without a display: somewhere the game is really shown, or the lens has nothing to look at.
                    .background { if Staging.name == "display" { GameOnScreen(screen: .display).frame(width: 120, height: 84) } }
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
                stage(UIDevice.current.userInterfaceIdiom == .pad ? .iPad : model.hinge == .closed ? .outer : .inner)
                    .overlay { if deck.open { DeckOverlay(deck: deck).transition(.opacity.combined(with: .offset(y: 30))) } }
                    .overlay(alignment: .top) { if touched, !deck.open { handle.transition(.opacity.combined(with: .offset(y: -20))) } }
                    .contentShape(.rect)
                    .onTapGesture { if !deck.open { showHandle() } }
            }
        }
        .background(.black)
        .animation(.smooth(duration: 0.28), value: deck.open)
        .animation(.smooth(duration: 0.25), value: touched)
        .onAppear {
            deck.player = player
            deck.pads = model.pads
            model.pads.give(toInterface: nil)
            model.pads.onTune = { [deck] in deck.open ? deck.close() : deck.show() }
            if player.sample { deck.show() }
            deck.stage(Staging.name)
        }
        .onDisappear { model.pads.onTune = nil; deck.close() }
        .onChange(of: question) { asked = Date() }
        .onChange(of: failure != nil || question != nil) { _, stuck in if stuck { model.pads.give(toInterface: answer) } else if !deck.open { model.pads.give(toInterface: nil) } }
        .overlay { status }
    }

    private func stage(_ screen: Screen) -> some View { GameOnScreen(screen: screen, deck: deck).ignoresSafeArea() }

    private var handle: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button { deck.show(); touched = false } label: { Label("Tune", systemImage: "slider.horizontal.3").padding(.horizontal, 20).frame(height: 46) }.glassEffect(.regular.interactive())
                Button { player.stop() } label: { Label("Leave", systemImage: "chevron.left").padding(.horizontal, 20).frame(height: 46) }.glassEffect(.regular.interactive())
            }
        }
        .buttonStyle(.plain).font(.body.weight(.medium)).foregroundStyle(.white).padding(.top, 20)
    }

    private func showHandle() {
        touched = true
        hide?.cancel()
        hide = Task { try? await Task.sleep(for: .seconds(3.5)); if !Task.isCancelled { touched = false } }
    }

    private var failure: String? { if case .failed(let why) = player.phase { why } else { nil } }

    private var question: RunningGame? { if case .asking(let other) = player.phase { other } else { nil } }

    private func answer(_ press: Press) {
        switch press {
        // The question can come in the middle of a game. A press that was meant for the game is no answer to it.
        case .accept: if failure != nil { player.tryAgain() } else if question != nil, Date().timeIntervalSince(asked) > 1 { player.closeAndPlay() }
        case .back: leave()
        default: break
        }
    }
    /// Home, where the running game comes first.
    private func leave() {
        player.stop()
        for pc in model.pcs { model.check(pc) }
    }

    @ViewBuilder private var status: some View {
        switch player.phase {
        case .starting(let words):
            VStack(spacing: 22) {
                Text(player.game?.name ?? "").font(.system(size: 40, weight: .bold).width(.expanded))
                HStack(spacing: 12) { ProgressView().tint(.white); Text(words).contentTransition(.opacity) }.font(.title3).foregroundStyle(.white.opacity(0.8))
                Button("Cancel") { player.stop() }.buttonStyle(.glass).controlSize(.large).padding(.top, 8)
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).ignoresSafeArea()
        case .holding(let words):
            HStack(spacing: 10) { ProgressView().tint(.white); Text(words) }.font(.callout.weight(.medium)).foregroundStyle(.white)
                .padding(.horizontal, 18).frame(height: 44).glassEffect().padding(.top, 18).frame(maxHeight: .infinity, alignment: .top)
        case .failed(let why):
            VStack(alignment: .leading, spacing: 16) {
                Text("The game is out of reach").font(.title.bold().width(.expanded))
                Text(why).font(.title3).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    BigButton("Try again", "arrow.clockwise") { player.tryAgain() }
                    Button("Leave") { player.stop() }.buttonStyle(.glass).controlSize(.large)
                    ShareLink(item: Diagnosis.report(model)) { Text("Report") }.buttonStyle(.glass).controlSize(.large)
                }
            }
            .foregroundStyle(.white).padding(30).frame(maxWidth: 560).glassEffect(.regular, in: .rect(cornerRadius: 34)).padding(24)
        case .asking(let other):
            let ask = other.question(on: player.pcName, next: true)
            VStack(alignment: .leading, spacing: 16) {
                Text(ask.title).font(.title.bold().width(.expanded)).fixedSize(horizontal: false, vertical: true)
                Text(ask.words).font(.title3).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    BigButton(ask.yes, "play.fill") { player.closeAndPlay() }
                    SmallButton("Keep it", .back) { leave() }
                }
            }
            .foregroundStyle(.white).padding(30).frame(maxWidth: 560).glassEffect(.regular, in: .rect(cornerRadius: 34)).padding(24)
        default: EmptyView()
        }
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
    @Environment(Player.self) private var player

    var body: some View {
        GameSurfaceView(pictures: player.pictures, drawing: player.drawing) { surface in
            guard let screen = surface.window?.windowScene?.screen else { return }
            let pixels = surface.pixels, hertz = screen.maximumFramesPerSecond, hdr = screen.potentialEDRHeadroom > 1.1
            Task { @MainActor in player.shown(on: self.screen, pixels: pixels, hertz: hertz, hdr: hdr) }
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
