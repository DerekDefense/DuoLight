import DuoCore
import Observation
import QuartzCore
import UIKit

/// While a game shows HDR on this device's own screen, sets that screen to the brightness that HDR is made for. Where that is, `WhiteSearch`
/// finds out. The player's own brightness comes back when the HDR picture ends, and whenever the app loses the screen.
@MainActor @Observable
final class ScreenLight {
    enum Wish: Equatable {
        /// No HDR picture, or the player doesn't want this.
        case nothing
        /// The picture is being changed or found again, so everything stays as it is.
        case same
        case own(DuoCore.Screen)
        /// A display at the end of a cable, which no app can set.
        case other
    }

    /// What the setting says about itself. Nil while there is nothing to say.
    private(set) var words: String?
    /// The brightness is being changed for the first time in this game, and the player should know.
    private(set) var isNew = false
    /// The screen that the game is on.
    @ObservationIgnored weak var panel: UIScreen?

    @ObservationIgnored private var search: WhiteSearch?
    @ObservationIgnored private var place: DuoCore.Screen?
    /// The player's own brightness, while the screen has another.
    @ObservationIgnored private var own: Double?
    /// The player moved the slider in this game.
    @ObservationIgnored private var isTheirs = false
    /// Since when something else is in front of the app, and the brightness that was there then.
    @ObservationIgnored private var awaySince: Date?
    @ObservationIgnored private var there: Double?
    /// The app was left. By the time it is opened again, iOS may have followed the light in the room, so a change says nothing about the player.
    @ObservationIgnored private var isFar = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var note: Task<Void, Never>?
    @ObservationIgnored private var wasTold = false
    /// What was right on each screen the last time.
    @ObservationIgnored private var known: [String: Double] = Saved.read("white") ?? [:]

    /// For the length of a game. `wish` is asked again and again.
    func begin(_ wish: @escaping @MainActor () -> Wish) {
        end()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.look(wish())
                try? await Task.sleep(for: .milliseconds(self.search?.isMoving == true && self.awaySince == nil ? 33 : 250))
            }
        }
    }

    func end() {
        loop?.cancel(); loop = nil
        note?.cancel(); isNew = false; wasTold = false
        letGo()
        isTheirs = false
    }

    /// The switch was used, so a slider that was moved before doesn't count any more.
    func startOver() { isTheirs = false; letGo() }

    /// The app isn't in front any more: iOS's Control Centre lies over it, or it is being left. After that it may be too late to put anything back.
    func away() {
        guard awaySince == nil else { return }
        awaySince = .now
        guard let panel else { return }
        there = own ?? Double(panel.brightness)
        if let own { panel.brightness = own; Self.forget() }
    }

    func leave() { away(); isFar = true }

    func back() {
        guard awaySince != nil else { return }
        seeSlider()
        awaySince = nil; there = nil; isFar = false
        // What there is now is the player's own.
        own = nil
        search?.comeBack()
    }

    /// If the app ended without tidying up, and the brightness is still the one it had set.
    static func recover(_ panel: UIScreen) {
        guard let left: Left = Saved.read(file) else { return }
        if abs(Double(panel.brightness) - left.set) < 0.03 { panel.brightness = left.own; Log.shared.add("Brightness: put back after an early end") }
        forget()
    }

    // MARK: Inside

    private struct Left: Codable { var own: Double, set: Double }
    private static let file = "brightness"
    private static func forget() { Saved.delete(file) }

    private func look(_ wish: Wish) {
        switch wish {
        case .nothing: letGo(); return
        case .other: letGo(); say("Only for this device's own screen. No app can set a display at the end of a cable."); return
        case .same: break
        case .own(let screen): if screen != place { start(on: screen) }
        }
        guard var search, let panel else { return }
        guard awaySince == nil else { seeSlider(); return }

        let reading = reading(panel), before = (state: search.state, seen: search.seen.count), isStill = own == nil
        if let next = search.look(reading, at: CACurrentMediaTime()), abs(next - reading.brightness) > 0.0005 {
            if isStill { own = reading.brightness; tell() }
            panel.brightness = next
            if let own, isStill || !search.isMoving { Saved.write(Left(own: own, set: next), Self.file) }
        }
        self.search = search

        if search.seen.count != before.seen, let last = search.seen.last { Log.shared.add(String(format: "Brightness: at %.3f the headroom is %.2f", last.brightness, last.headroom)) }
        if search.state != before.state {
            Log.shared.add(String(format: "Brightness: %@ at %.3f, headroom %.2f, own %.3f", "\(search.state)", reading.brightness, reading.headroom, own ?? reading.brightness))
            if Staging.isOn { print("CHECK brightness: \(search.state)") }
            switch search.state {
            case .right: if let place, let found = search.found { known[place.rawValue] = found; Saved.write(known, "white") }
            // From here on the brightness is the player's, or iOS's.
            case .yours: isTheirs = true; own = nil; Self.forget()
            case .restless: own = nil; Self.forget()
            case .looking, .unknown: break
            }
        }
        // It is back where it was, and the player may move it now.
        if search.state == .unknown, !search.isMoving, own != nil { own = nil; Self.forget() }
        say(search.words(reading))
    }

    private func start(on screen: DuoCore.Screen) {
        place = screen; search = nil
        guard let panel else { place = nil; return }
        // Apple's mode for exact work holds white at 100 nits and shows HDR as it is, up to 1,000.
        if [.enabled, .limited].contains(panel.referenceDisplayModeStatus) { giveBack(); say("Reference Mode is on, so iOS shows HDR exactly already."); return }
        let limit = Double(panel.potentialEDRHeadroom)
        search = WhiteSearch(limit: limit, most: Double(Ability.peak(headroom: limit)), remembered: known[screen.rawValue])
        if isTheirs { search?.leaveIt() }
        Log.shared.add(String(format: "Brightness: %@, headroom %.2f of %.2f at %.3f", screen.rawValue, panel.currentEDRHeadroom, limit, panel.brightness))
    }

    private func reading(_ panel: UIScreen) -> WhiteSearch.Reading {
        .init(brightness: Double(panel.brightness), headroom: Double(panel.currentEDRHeadroom), isHot: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
    }

    /// While the app isn't in front, the player's own brightness is there. If it changes, that was their hand.
    private func seeSlider() {
        guard !isFar, let awaySince, let there, let panel, let state = search?.state, state == .looking || state == .right,
              Date.now.timeIntervalSince(awaySince) > 0.4, abs(Double(panel.brightness) - there) > 0.03 else { return }
        search?.leaveIt()
        isTheirs = true; own = nil
        Log.shared.add(String(format: "Brightness: the player chose %.3f", panel.brightness))
        if let search { say(search.words(reading(panel))) }
    }

    private func giveBack() {
        if let own, let panel, awaySince == nil {
            panel.brightness = own
            Log.shared.add(String(format: "Brightness: %.3f again, the player's own", own))
        }
        if own != nil { own = nil; Self.forget() }
    }
    private func letGo() { giveBack(); search = nil; place = nil; say(nil) }
    private func say(_ now: String?) { if words != now { words = now } }

    /// Once in a game, and only the first few times.
    private func tell() {
        let key = "brightnessTold", times = UserDefaults.standard.integer(forKey: key)
        guard !wasTold, times < 3 else { return }
        wasTold = true
        UserDefaults.standard.set(times + 1, forKey: key)
        isNew = true
        note = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { self?.isNew = false }
        }
    }

    /// For pictures of the app.
    func pose(_ state: String?) {
        var search = WhiteSearch(limit: state == "unknown" ? 1 : 8, most: 1600, remembered: 0.5)
        if state == "right" { for i in 0..<20 { _ = search.look(.init(brightness: 0.5, headroom: 7.6), at: Double(i) / 4) } }
        if state == "yours" { search.leaveIt() }
        say(search.words(.init(brightness: 0.8, headroom: 2.8)))
    }
    func poseNote() { isNew = true }
}
