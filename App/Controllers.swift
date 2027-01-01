import CoreHaptics
import DuoCore
@preconcurrency import GameController
import Observation
import QuartzCore

/// What a press means in DuoLight's own screens.
enum Press { case up, down, left, right, accept, back, first, second, previous, next, tune, home }

/// Every connected controller: to the game while playing, to the interface otherwise.
@MainActor @Observable
final class Controllers {
    private(set) var connected: [Seat] = []
    /// The home screen's, and those of the pages that open over it.
    @ObservationIgnored var home: ((Press) -> Void)?
    @ObservationIgnored var pages: [HomeView.Sheet: (Press) -> Void] = [:]
    /// Set by the player, as home and game are both there for a moment while one fades into the other, and neither knows about the other.
    @ObservationIgnored var atHome = true { didSet { if atHome != oldValue { for seat in connected { seat.waitForRelease = seat.isHeld } } } }
    /// Set while something that lies over the game wants the presses. The game then sees nothing pressed.
    @ObservationIgnored private var interface: ((Press) -> Void)?
    /// Who gets the presses now. Nobody means the game.
    var taker: ((Press) -> Void)? { atHome ? home : interface }
    @ObservationIgnored var sticks: ((_ left: SIMD2<Float>, _ right: SIMD2<Float>, _ zoom: Float) -> Void)?
    /// Both middle buttons together, in a game.
    @ObservationIgnored var onBoth: ((BothMiddleButtons.Act) -> Void)?
    /// Whether they would close the menu now, and not open it.
    @ObservationIgnored var menuIsOpen: (() -> Bool)?
    /// A middle button was held while the menu was open.
    @ObservationIgnored var onSteam: ((SteamMenu) -> Void)?
    @ObservationIgnored var playing = false { didSet { if playing != oldValue { announce() } } }
    @ObservationIgnored let feedback = Feedback()
    @ObservationIgnored private var setup: Setup?
    var used = false   // true once a controller was touched, so hints show its buttons

    init() {
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        }
        GCController.shouldMonitorBackgroundEvents = false
        refresh()
        feedback.owner = self
    }

    private func refresh() {
        let now = GCController.controllers().filter { $0.extendedGamepad != nil }
        for seat in connected where !now.contains(where: { $0 === seat.controller }) { seat.leave() }
        connected.removeAll { seat in !now.contains { $0 === seat.controller } }
        for controller in now where !connected.contains(where: { $0.controller === controller }) {
            let number = (0..<16).first { n in !connected.contains { $0.number == n } } ?? 0
            connected.append(Seat(controller, number: number, hub: self))
        }
        feedback.use(connected)
        if let setup { use(setup) }      // one that comes back is a new one, and knows nothing
        announce()
    }

    var mask: UInt16 { connected.reduce(0) { $0 | 1 << UInt16($1.number) } }

    /// Tells the PC which controllers there are. Asked for again whenever a stream starts.
    func announce() {
        guard playing else { return }
        for seat in connected { GameInput.arrived(seat.number, all: mask, seat.traits); GameInput.send(Pad(), player: seat.number, all: mask); seat.sendBattery() }
    }

    func use(_ setup: Setup) {
        self.setup = setup
        feedback.rumbleStrength = setup.number(.rumble) / 100
        feedback.triggerStrength = setup.number(.triggerStrength) / 100
        feedback.lightAllowed = setup.flag(.light)
        for seat in connected {
            seat.deadZone = Float(setup.number(.deadZone) / 100)
            seat.swap = setup.flag(.swapButtons)
            seat.touchpadOn = setup.flag(.touchpad)
            seat.motionOn = setup.flag(.motion)
            seat.middle.on = setup.flag(.holdForSteam)
        }
    }

    /// Hands the controller to what lies over the game, or back to the game, letting go of everything held.
    /// With `onceLetGo`, and in the game, what is pressed at this moment doesn't count until it was let go.
    func give(toInterface press: ((Press) -> Void)?, onceLetGo: Bool = false) {
        interface = press
        if playing { for seat in connected { GameInput.send(Pad(), player: seat.number, all: mask) } }
        for seat in connected { seat.waitForRelease = (press == nil || onceLetGo) && seat.isHeld }
    }

    /// Opens one of Steam's menus on the PC.
    func open(_ menu: SteamMenu) {
        guard playing else { return }
        if let seat = connected.first { seat.press(menu.presses) } else { GameInput.keys(for: menu) }
    }

    func setMotion(_ player: Int, gyro: Bool, hertz: Int) { connected.first { $0.number == player }?.setMotion(gyro: gyro, hertz: hertz) }
}

/// One controller.
@MainActor
final class Seat {
    let controller: GCController, number: Int
    let traits: PadTraits
    var deadZone: Float = 0.05, swap = false, touchpadOn = true
    var motionOn = true { didSet { updateMotion() } }
    /// After the interface closes, what is still held doesn't count until it was let go.
    var waitForRelease = false { didSet { forGame = []; lastDirection = nil; held?.invalidate(); patience?.invalidate(); _ = middle.see([], at: 0) } }
    var isHeld: Bool { !last.buttons.isEmpty || [last.left.x, last.left.y, last.right.x, last.right.y, last.l2, last.r2].contains { abs($0) > 0.5 } }
    var middle = MiddleButtons()
    /// What the game gets of the buttons now, and what is pressed for the player on top of it.
    private var forGame: Pad.Buttons = [], extra: Pad.Buttons = []
    private var pressing: Task<Void, Never>?, patience: Timer?
    private var both = BothMiddleButtons(), leaving: Timer?
    private weak var hub: Controllers?
    private var last = Pad(), lastDirection: Press?, held: Timer?
    private var fingers: [Bool] = [false, false]
    private var rates = (gyro: 0, acceleration: 0), lastMotion = (gyro: 0.0, acceleration: 0.0)
    private var tuneAt: Date?

    init(_ controller: GCController, number: Int, hub: Controllers) {
        self.controller = controller; self.number = number; self.hub = hub
        let pad = controller.extendedGamepad!
        var t = PadTraits()
        switch controller.productCategory {
        case GCProductCategoryDualSense, GCProductCategoryDualShock4: t.family = .playStation
        case GCProductCategoryXboxOne: t.family = .xbox
        case let other where other.contains("Switch") || other.contains("Joy-Con"): t.family = .nintendo
        default: t.family = .unknown
        }
        t.buttons = [.up, .down, .left, .right, .a, .b, .x, .y, .menu, .l1, .r1]
        if pad.buttonOptions != nil { t.buttons.insert(.options) }
        if pad.buttonHome != nil { t.buttons.insert(.home) }
        if pad.leftThumbstickButton != nil { t.buttons.insert([.l3, .r3]) }
        let places = controller.haptics?.supportedLocalities ?? []
        t.rumble = !places.isEmpty
        t.triggerRumble = places.contains(.leftTrigger) || pad is GCDualSenseGamepad
        t.touchpad = pad is GCDualSenseGamepad || pad is GCDualShockGamepad
        if t.touchpad { t.buttons.insert(.touchpad) }
        if pad is GCXboxGamepad { t.buttons.insert([.share, .paddle1, .paddle2, .paddle3, .paddle4]) }
        t.acceleration = controller.motion.map { $0.hasGravityAndUserAcceleration || $0.sensorsRequireManualActivation } ?? false
        t.rotation = controller.motion?.hasRotationRate ?? false
        t.battery = controller.battery != nil
        t.light = controller.light != nil
        traits = t

        controller.playerIndex = GCControllerPlayerIndex(rawValue: min(number, 3)) ?? .index1
        // The app reads presses itself; the system's own gestures on these buttons would get in the way of a game.
        for element in [pad.buttonOptions, pad.buttonMenu, pad.buttonHome] { element?.preferredSystemGestureState = .disabled }
        pad.valueChangedHandler = { [weak self] pad, _ in MainActor.assumeIsolated { self?.changed(pad) } }
        if let dual = pad as? GCDualSenseGamepad { watch(dual.touchpadPrimary, 0); watch(dual.touchpadSecondary, 1) }
        if let dual = pad as? GCDualShockGamepad { watch(dual.touchpadPrimary, 0); watch(dual.touchpadSecondary, 1) }
        controller.motion?.valueChangedHandler = { [weak self] motion in MainActor.assumeIsolated { self?.moved(motion) } }
    }

    func leave() { held?.invalidate(); if both.isDown { leaving?.invalidate(); hub?.onBoth?(.stay) }; controller.motion?.sensorsActive = false; if hub?.playing == true { GameInput.send(Pad(), player: number, all: (hub?.mask ?? 0) & ~(1 << UInt16(number))) } }

    private func read(_ pad: GCExtendedGamepad) -> Pad {
        var p = Pad(), b = Pad.Buttons()
        func on(_ button: GCControllerButtonInput?, _ flag: Pad.Buttons) { if button?.isPressed == true { b.insert(flag) } }
        on(pad.dpad.up, .up); on(pad.dpad.down, .down); on(pad.dpad.left, .left); on(pad.dpad.right, .right)
        on(pad.buttonA, swap ? .b : .a); on(pad.buttonB, swap ? .a : .b); on(pad.buttonX, swap ? .y : .x); on(pad.buttonY, swap ? .x : .y)
        on(pad.leftShoulder, .l1); on(pad.rightShoulder, .r1); on(pad.leftThumbstickButton, .l3); on(pad.rightThumbstickButton, .r3)
        on(pad.buttonMenu, .menu); on(pad.buttonOptions, .options); on(pad.buttonHome, .home)
        if let dual = pad as? GCDualSenseGamepad { on(dual.touchpadButton, .touchpad) }
        if let dual = pad as? GCDualShockGamepad { on(dual.touchpadButton, .touchpad) }
        if let xbox = pad as? GCXboxGamepad { on(xbox.buttonShare, .share); on(xbox.paddleButton1, .paddle1); on(xbox.paddleButton2, .paddle2); on(xbox.paddleButton3, .paddle3); on(xbox.paddleButton4, .paddle4) }
        p.buttons = b
        p.l2 = pad.leftTrigger.value; p.r2 = pad.rightTrigger.value
        p.left = Pad.centred([pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value], deadZone: deadZone)
        p.right = Pad.centred([pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value], deadZone: deadZone)
        return p
    }

    private func changed(_ gamepad: GCExtendedGamepad) {
        guard let hub else { return }
        let pad = read(gamepad), before = last.buttons, pressed = pad.buttons.subtracting(before)
        last = pad
        if !hub.used { hub.used = true }

        // Both small middle buttons together open and close the menu from anywhere in a game, and leave it when they are kept down.
        let two: Pad.Buttons = [.menu, .options]
        if both.isDown || !hub.atHome { seeBoth() }
        if pad.buttons.isSuperset(of: two) {
            if !before.isSuperset(of: two) { waitForRelease = true }
            return
        }
        if let interface = hub.taker {
            if waitForRelease { if !isHeld { waitForRelease = false }; return }
            // Held, a middle button opens Steam's menus from here too. Then it isn't known yet what a press of it is for.
            let mayHold = hub.playing && middle.on
            // Fixed to the button's place, whatever the game's lettering.
            for (button, press) in [(Pad.Buttons.a, Press.accept), (.b, .back), (.x, .first), (.y, .second), (.l1, .previous), (.r1, .next), (.menu, .tune)] where pressed.contains(button) && !(mayHold && button == .menu) { interface(press) }
            if mayHold { look() }
            direction(pad, interface)
            hub.sticks?(pad.left, pad.right, pad.r2 - pad.l2)
        } else if hub.playing {
            if waitForRelease { if pad.buttons.isEmpty { waitForRelease = false } else { return } }
            look()
        }
    }

    private func seeBoth() {
        guard let hub else { return }
        let wasDown = both.isDown
        let act = both.see(last.buttons, menuIsOpen: hub.menuIsOpen?() ?? false, at: CACurrentMediaTime())
        if both.isDown != wasDown {
            leaving?.invalidate()
            // A little later than the time that counts, so that it is surely over.
            if both.isDown { leaving = Timer.scheduledTimer(withTimeInterval: BothMiddleButtons.patience + 0.01, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.seeBoth() } } }
        }
        if let act { hub.onBoth?(act) }
    }

    /// Finds out what the two middle buttons are for, and passes on what belongs to the game.
    private func look() {
        guard let hub else { return }
        let seen = middle.see(last.buttons, at: CACurrentMediaTime())
        forGame = seen.game
        patience?.invalidate()
        if !middle.waiting.isEmpty {
            patience = Timer.scheduledTimer(withTimeInterval: MiddleButtons.patience, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { if let self, !self.waitForRelease { self.look() } }
            }
        }
        if let interface = hub.taker {
            if let menu = seen.menu { hub.onSteam?(menu) } else if seen.short == .menu { interface(.tune) }
        } else if let menu = seen.menu { press(menu.presses) } else if !seen.short.isEmpty { press([seen.short]) } else { send() }
    }

    private func send() {
        guard let hub, hub.playing else { return }
        var pad = waitForRelease || hub.taker != nil ? Pad() : last
        pad.buttons = forGame.union(extra)
        GameInput.send(pad, player: number, all: hub.mask)
    }

    /// Presses buttons for the player, one step after the other, each long enough for a game to see it.
    func press(_ steps: [Pad.Buttons]) {
        pressing?.cancel()
        pressing = Task { [weak self] in
            for step in steps + [[]] {
                guard !Task.isCancelled else { return }
                self?.extra = step
                self?.send()
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func direction(_ pad: Pad, _ interface: @escaping (Press) -> Void) {
        var way: Press?
        if pad.buttons.contains(.up) || pad.left.y > 0.6 { way = .up }
        if pad.buttons.contains(.down) || pad.left.y < -0.6 { way = .down }
        if pad.buttons.contains(.left) || pad.left.x < -0.6 { way = .left }
        if pad.buttons.contains(.right) || pad.left.x > 0.6 { way = .right }
        guard way != lastDirection else { return }
        lastDirection = way
        held?.invalidate()
        guard let way else { return }
        interface(way)
        held = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.held = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.hub?.taker?(way) } }
            }
        }
    }

    private func watch(_ pad: GCControllerDirectionPad, _ finger: Int) {
        pad.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated {
                guard let self, let hub = self.hub, hub.playing, hub.taker == nil, self.touchpadOn else { return }
                // Apple reports exactly 0, 0 when the finger is gone.
                let down = x != 0 || y != 0
                let touch: GameInput.Touch = down ? (self.fingers[finger] ? .move : .down) : .up
                if !down && !self.fingers[finger] { return }
                self.fingers[finger] = down
                GameInput.touchpad(self.number, touch, finger: UInt32(finger), x: (x + 1) / 2, y: (1 - y) / 2)
            }
        }
    }

    func setMotion(gyro: Bool, hertz: Int) {
        if gyro { rates.gyro = hertz } else { rates.acceleration = hertz }
        updateMotion()
    }
    private func updateMotion() {
        guard let motion = controller.motion, motion.sensorsRequireManualActivation else { return }
        motion.sensorsActive = motionOn && (rates.gyro > 0 || rates.acceleration > 0)
    }

    private func moved(_ motion: GCMotion) {
        guard let hub, hub.playing, motionOn, hub.taker == nil else { return }
        let now = CACurrentMediaTime()
        // The axes and signs Moonlight settled on, which Sunshine expects.
        if rates.gyro > 0, motion.hasRotationRate, now - lastMotion.gyro > 0.9 / Double(rates.gyro) {
            lastMotion.gyro = now
            let r = motion.rotationRate, k = 180 / Double.pi
            GameInput.rotation(number, Float(r.x * k), Float(r.z * k), Float(-r.y * k))
        }
        if rates.acceleration > 0, now - lastMotion.acceleration > 0.9 / Double(rates.acceleration) {
            lastMotion.acceleration = now
            let a = motion.acceleration
            GameInput.acceleration(number, Float(a.x * -9.80665), Float(a.y * -9.80665), Float(a.z * -9.80665))
        }
    }

    func sendBattery() {
        guard let battery = controller.battery else { return }
        GameInput.battery(number, level: battery.batteryLevel, charging: battery.batteryState == .charging, full: battery.batteryState == .full)
    }
}

/// What the game sends back: shaking, trigger effects and light.
final class Feedback: ControllerSink, @unchecked Sendable {
    @MainActor weak var owner: Controllers?
    private let queue = DispatchQueue(label: "Controller feedback", qos: .userInteractive)
    private var motors: [Int: Motors] = [:], controllers: [Int: GCController] = [:]
    var rumbleStrength = 1.0, triggerStrength = 1.0, lightAllowed = true

    @MainActor func use(_ seats: [Seat]) {
        let now = Dictionary(uniqueKeysWithValues: seats.map { ($0.number, $0.controller) })
        queue.async { [self] in
            for (number, _) in controllers where now[number] !== controllers[number] { motors[number]?.stop(); motors[number] = nil }
            controllers = now
            for (number, controller) in now where motors[number] == nil { motors[number] = Motors(controller) }
        }
    }

    func rumble(_ player: Int, low: Double, high: Double) { queue.async { [self] in motors[player]?.shake(low: low * rumbleStrength, high: high * rumbleStrength) } }
    func rumbleTriggers(_ player: Int, left: Double, right: Double) { queue.async { [self] in motors[player]?.shakeTriggers(left: left * triggerStrength, right: right * triggerStrength) } }
    func motion(_ player: Int, gyro: Bool, hertz: Int) { DispatchQueue.main.async { [self] in MainActor.assumeIsolated { owner?.setMotion(player, gyro: gyro, hertz: hertz) } } }
    func light(_ player: Int, red: Double, green: Double, blue: Double) {
        queue.async { [self] in if lightAllowed { controllers[player]?.light?.color = GCColor(red: Float(red), green: Float(green), blue: Float(blue)) } }
    }
    func triggers(_ player: Int, left: (UInt8, [UInt8])?, right: (UInt8, [UInt8])?) {
        queue.async { [self] in
            guard let pad = controllers[player]?.extendedGamepad as? GCDualSenseGamepad else { return }
            if let left { apply(TriggerEffect(type: left.0, left.1), to: pad.leftTrigger) }
            if let right { apply(TriggerEffect(type: right.0, right.1), to: pad.rightTrigger) }
        }
    }

    private func apply(_ effect: TriggerEffect, to trigger: GCDualSenseAdaptiveTrigger) {
        let k = Float(triggerStrength)
        guard k > 0 else { trigger.setModeOff(); return }
        func ten(_ v: [Float]) -> (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) {
            let v = v.map { $0 * k }
            return (v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9])
        }
        switch effect {
        case .off: trigger.setModeOff()
        case .resist(let zones): trigger.setModeFeedback(resistiveStrengths: .init(values: ten(zones)))
        case .snap(let from, let to, let strength): trigger.setModeWeaponWithStartPosition(from, endPosition: to, resistiveStrength: strength * k)
        case .shake(let zones, let hertz): trigger.setModeVibration(amplitudes: .init(values: ten(zones)), frequency: min(hertz / 255, 1))
        }
    }

    func silence() { queue.async { [self] in for m in motors.values { m.shake(low: 0, high: 0); m.shakeTriggers(left: 0, right: 0) }
        for c in controllers.values { if let pad = c.extendedGamepad as? GCDualSenseGamepad { pad.leftTrigger.setModeOff(); pad.rightTrigger.setModeOff() } } } }
}

/// The motors of one controller, as players that never end and are turned up and down.
private final class Motors {
    private final class Motor {
        let engine: CHHapticEngine, player: CHHapticAdvancedPatternPlayer
        var level: Float = 0
        init?(_ controller: GCController, _ place: GCHapticsLocality, sharpness: Float) {
            guard let engine = controller.haptics?.createEngine(withLocality: place) else { return nil }
            engine.isAutoShutdownEnabled = false
            engine.playsHapticsOnly = true
            do {
                try engine.start()
                let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [.init(parameterID: .hapticIntensity, value: 1), .init(parameterID: .hapticSharpness, value: sharpness)], relativeTime: 0, duration: 30)
                player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
                player.loopEnabled = true
            } catch { return nil }
            self.engine = engine
            engine.resetHandler = { [weak engine] in try? engine?.start() }
        }
        func set(_ value: Double) {
            let value = Float(max(0, min(1, value)))
            guard value != level else { return }
            do {
                if value > 0 {
                    if level == 0 { try player.start(atTime: 0) }
                    try player.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: value, relativeTime: 0)], atTime: 0)
                } else { try player.stop(atTime: 0) }
                level = value
            } catch { level = 0 }
        }
    }

    private let low: Motor?, high: Motor?, left: Motor?, right: Motor?

    init(_ controller: GCController) {
        let places = controller.haptics?.supportedLocalities ?? []
        if places.contains(.leftHandle), places.contains(.rightHandle) {
            low = Motor(controller, .leftHandle, sharpness: 0.1); high = Motor(controller, .rightHandle, sharpness: 0.9)
        } else if !places.isEmpty { low = Motor(controller, .default, sharpness: 0.4); high = nil } else { low = nil; high = nil }
        left = places.contains(.leftTrigger) ? Motor(controller, .leftTrigger, sharpness: 0.6) : nil
        right = places.contains(.rightTrigger) ? Motor(controller, .rightTrigger, sharpness: 0.6) : nil
    }
    func shake(low a: Double, high b: Double) { if let high { low?.set(a); high.set(b) } else { low?.set(max(a, b)) } }
    func shakeTriggers(left a: Double, right b: Double) { left?.set(a); right?.set(b) }
    func stop() { [low, high, left, right].forEach { $0?.engine.stop() } }
}
