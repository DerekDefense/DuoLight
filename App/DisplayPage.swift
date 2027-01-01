import DuoCore
import SwiftUI
import UIKit

/// This device while a big display has the game: a touchpad for the PC's pointer, and what a finger needs to steer by. It is nearly
/// dark, and nothing on it moves by itself.
struct DisplayPage: View {
    let deck: Deck
    @Environment(Player.self) private var player
    @State private var touched = false

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 2) {
                Text(player.game?.name ?? "DuoLight").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("Now on the display").font(.caption)
            }
            .foregroundStyle(.white.opacity(0.45))
            ZStack {
                TouchArea(touched: { if !touched { touched = true } }, act: act)
                    .accessibilityElement().accessibilityLabel("Touchpad for the PC’s pointer")
                if !touched { Text("Drag to move the pointer. Tap to click, with two fingers to right click.").font(.callout).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.3)).padding().allowsHitTesting(false) }
            }
            // Between two versions of the picture, the buttons for that are all there is to do.
            if deck.comparison != nil { CompareButtons(deck: deck) }
            else {
                // The note about a slow Wi-Fi is on the display, and its button here.
                if let choice = player.slowChoice { Button(choice.words) { player.actOnSlow() }.buttonStyle(.glass).font(.footnote.weight(.semibold)) }
                row
            }
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).foregroundStyle(.white)
        .overlay {
            if deck.open, deck.hand == .finger, deck.comparison == nil {
                ZStack(alignment: .trailing) {
                    Color.black.opacity(0.4).contentShape(.rect).onTapGesture { deck.close() }
                    TouchMenu(deck: deck).padding(12)
                }
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.25), value: deck.comparison == nil)
    }

    private var row: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                key("Menu", "slider.horizontal.3") { if deck.open { deck.use(.finger) } else { deck.show(.finger) } }
                key("Keyboard", "keyboard") { if deck.typing { deck.typing = false } else { deck.type() } }
                if !player.sample {
                    key("Steam menu", "sidebar.left") { deck.steam(.steam) }
                    key("Quick Access", "sidebar.right") { deck.steam(.quickAccess) }
                }
                key("Leave", "chevron.left") { player.stop() }
            }
        }
        .frame(maxWidth: 720)
    }

    private func key(_ words: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3)
                Text(words).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 2).frame(maxWidth: .infinity).frame(height: 76).contentShape(.rect)
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
    }

    private func act(_ act: Trackpad.Act) {
        switch act {
        case .release: GameInput.click(false)
        // Between two versions of the picture, the finger moves the line.
        case .move(let x, _) where deck.comparison != nil: deck.move(line: deck.line + Float(x) / 900)
        case _ where deck.comparison != nil: break
        case .move(let x, let y): GameInput.moveMouse(x, y)
        case .scroll(let amount): GameInput.scroll(amount)
        case .press: GameInput.click(true)
        case .click(let right):
            GameInput.click(true, right: right)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { GameInput.click(false, right: right) }
        }
    }
}

// MARK: The touchpad

/// The fingers, as they are. What they mean is for `Trackpad` to say.
private struct TouchArea: UIViewRepresentable {
    let touched: () -> Void, act: (Trackpad.Act) -> Void
    func makeUIView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateUIView(_ view: Surface, context: Context) { view.touched = touched; view.act = act }

    final class Surface: UIView {
        var touched: () -> Void = {}, act: (Trackpad.Act) -> Void = { _ in }
        private var pad = Trackpad()
        private var fingers: [ObjectIdentifier: (number: Int, place: SIMD2<Double>)] = [:]
        private var count = 0
        private var patience: Timer?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
        }
        required init?(coder: NSCoder) { fatalError() }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            touched()
            for touch in touches { count += 1; fingers[ObjectIdentifier(touch)] = (count, place(of: touch)) }
            tell(event)
            // A finger that rests holds the button.
            patience?.invalidate()
            patience = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { if let self { self.pad.rest(at: ProcessInfo.processInfo.systemUptime).forEach(self.act) } }
            }
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches { fingers[ObjectIdentifier(touch)]?.place = place(of: touch) }
            tell(event)
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches { fingers[ObjectIdentifier(touch)] = nil }
            tell(event)
            if fingers.isEmpty { patience?.invalidate() }
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { letGo() }
        override func willMove(toWindow window: UIWindow?) {
            super.willMove(toWindow: window)
            if window == nil { letGo() }
        }

        private func place(of touch: UITouch) -> SIMD2<Double> {
            let point = touch.location(in: self)
            return SIMD2(Double(point.x), Double(point.y))
        }
        private func tell(_ event: UIEvent?) {
            let now = Dictionary(uniqueKeysWithValues: fingers.values.map { ($0.number, $0.place) })
            pad.see(now, at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime).forEach(act)
        }
        private func letGo() {
            patience?.invalidate()
            fingers = [:]
            pad.cancel().forEach(act)
        }
    }
}

// MARK: The keyboard

/// Brings the system's keyboard, and types on the PC what is typed on it. It is there as long as the keyboard is wanted. What is typed
/// is passed on and kept nowhere.
struct KeyboardCatcher: UIViewRepresentable {
    let closed: () -> Void
    func makeUIView(context: Context) -> KeyCatcher { KeyCatcher() }
    func updateUIView(_ view: KeyCatcher, context: Context) { view.closed = closed }
}

final class KeyCatcher: UIView, UIKeyInput {
    var closed: () -> Void = {}
    private var typing = Typing()
    private lazy var row = KeyRow { [weak self] in self?.tapped($0) }

    // Nothing is to be put right or suggested: games get what is typed.
    var autocorrectionType = UITextAutocorrectionType.no
    var autocapitalizationType = UITextAutocapitalizationType.none
    var spellCheckingType = UITextSpellCheckingType.no
    var smartQuotesType = UITextSmartQuotesType.no
    var smartDashesType = UITextSmartDashesType.no
    var smartInsertDeleteType = UITextSmartInsertDeleteType.no
    var inlinePredictionType = UITextInlinePredictionType.no
    var keyboardAppearance = UIKeyboardAppearance.dark

    override var canBecomeFirstResponder: Bool { true }
    override var inputAccessoryView: UIView? { row }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Once it has its place, or the system turns it down.
        if window != nil { DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() } }
    }
    override func resignFirstResponder() -> Bool {
        let gone = super.resignFirstResponder()
        // Not while SwiftUI is in the middle of taking this view away.
        if gone { typing.clear(); row.show(typing.held); DispatchQueue.main.async { [closed] in closed() } }
        return gone
    }

    var hasText: Bool { true }     // so that Delete always comes
    func insertText(_ text: String) { send(typing.type(text)) }
    func deleteBackward() { send(typing.press(.backspace)) }

    private func tapped(_ key: KeyRow.Key) {
        switch key {
        case .special(let one): send(typing.press(one))
        case .modifier(let one): typing.toggle(one); row.show(typing.held)
        case .close: _ = resignFirstResponder()
        }
    }
    private func send(_ strokes: [Stroke]) {
        GameInput.type(strokes)
        row.show(typing.held)
    }
}

/// The keys that the system's keyboard lacks, above it.
final class KeyRow: UIInputView {
    enum Key { case special(SpecialKey), modifier(Modifier), close }
    private var modifiers: [(Modifier, UIButton)] = []

    init(_ tapped: @escaping (Key) -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 52), inputViewStyle: .keyboard)
        let keys: [(String?, String?, String, Key)] = [
            ("Esc", nil, "Escape", .special(.escape)), ("Tab", nil, "Tab", .special(.tab)),
            ("Ctrl", nil, "Control", .modifier(.control)), ("Alt", nil, "Alt", .modifier(.alt)), ("Shift", nil, "Shift", .modifier(.shift)),
            (nil, "arrow.left", "Left", .special(.left)), (nil, "arrow.up", "Up", .special(.up)), (nil, "arrow.down", "Down", .special(.down)), (nil, "arrow.right", "Right", .special(.right)),
            ("Del", nil, "Delete", .special(.delete)), (nil, "keyboard.chevron.compact.down", "Close the keyboard", .close),
        ]
        let buttons = keys.map { title, symbol, name, key in
            var look = UIButton.Configuration.gray()
            look.title = title
            look.image = symbol.flatMap { UIImage(systemName: $0) }
            look.contentInsets = .zero
            look.titleLineBreakMode = .byClipping
            // Small enough for eleven keys on an upright iPhone.
            look.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { old in var new = old; new.font = .systemFont(ofSize: 13, weight: .semibold); return new }
            let button = UIButton(configuration: look, primaryAction: UIAction { _ in tapped(key) })
            button.accessibilityLabel = name
            if case .modifier(let one) = key { modifiers.append((one, button)) }
            return button
        }
        let row = UIStackView(arrangedSubviews: buttons)
        row.distribution = .fillEqually
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 4), row.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -4),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        show([])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Which of Ctrl, Alt and Shift stay on for the next key.
    func show(_ held: Set<Modifier>) {
        for (one, button) in modifiers {
            let on = held.contains(one)
            button.configuration?.baseBackgroundColor = on ? UIColor.white : UIColor.white.withAlphaComponent(0.16)
            button.configuration?.baseForegroundColor = on ? .black : .white
            button.isSelected = on
        }
    }
}
