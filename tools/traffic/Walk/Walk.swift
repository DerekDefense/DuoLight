import XCTest

/// Goes through DuoLight as a user will, on a simulator: first start, finding the PC, pairing, a game, the touch menu, folding,
/// leaving, the report, background and back, and five idle minutes. It says when each part begins, so that the recording made
/// meanwhile (traffic_on_mac.sh) can be cut into the same parts.
///
/// What only the Mac outside can do, it asks for through files in /tmp/duolight-walk: typing the PIN on the PC, folding the
/// device, taking a picture.
final class Walk: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.derekdefense.duolight")
    private let folder = URL(filePath: "/tmp/duolight-walk")
    private var asked = 0
    private var missed: [String] = []

    private func add(_ line: String, to file: String) {
        let url = folder.appending(path: file)
        guard let handle = try? FileHandle(forWritingTo: url) else { try? Data((line + "\n").utf8).write(to: url); return }
        handle.seekToEndOfFile(); handle.write(Data((line + "\n").utf8)); try? handle.close()
    }
    private func part(_ name: String) { add(String(format: "%.3f\t%@", Date().timeIntervalSince1970, name), to: "parts"); print("PART \(name)") }

    /// Asks the script outside and waits until it has done it.
    private func ask(_ what: String, patience: TimeInterval = 100) {
        asked += 1
        let answer = folder.appending(path: "done.\(asked)").path
        add("\(asked)\t\(what)", to: "asks")
        let end = Date() + patience
        while !FileManager.default.fileExists(atPath: answer), Date() < end { Thread.sleep(forTimeInterval: 0.3) }
        if !FileManager.default.fileExists(atPath: answer) { miss("nobody answered: \(what)") }
    }
    private func miss(_ what: String) { missed.append(what); print("MISSED \(what)") }
    private func rest(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    @discardableResult private func press(_ name: String, wait: TimeInterval = 15) -> Bool {
        let button = app.buttons[name].firstMatch
        guard button.waitForExistence(timeout: wait) else { miss("no button \(name)"); return false }
        button.tap()
        return true
    }

    /// A touch opens the side panel. A second touch beside it closes it.
    private var picture: XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)) }
    private var panel: XCUIElement { app.scrollViews.firstMatch }

    private func openMenu() -> Bool {
        for _ in 1...4 {
            if app.staticTexts["The game is out of reach"].exists { break }
            if !panel.exists { picture.tap() }
            if panel.waitForExistence(timeout: 3), app.buttons["Leave"].firstMatch.waitForExistence(timeout: 2) { return true }
        }
        miss("the game menu didn't open")
        return false
    }

    /// Visit the controls in order. Drag along the margin, clear of sliders, and
    /// stop the scroll before lifting the finger so short screens don't skip a row.
    private func reveal(_ control: XCUIElement, _ name: String) -> Bool {
        let list = panel
        for _ in 1...24 {
            guard list.exists else { break }
            let bounds = list.frame
            let row = control.exists ? control.frame : .zero
            if !row.isEmpty, bounds.insetBy(dx: 0, dy: 8).contains(row), control.isHittable { return true }
            let above = !row.isEmpty && row.minY < bounds.minY + 8
            let top = list.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.2))
            let bottom = list.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.8))
            (above ? top : bottom).press(forDuration: 0.1, thenDragTo: above ? bottom : top, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        miss("couldn't reach \(name) in the game menu")
        return false
    }

    private func change(_ control: XCUIElement, _ name: String, reconnect: Bool = false, action: () -> Void) {
        guard reveal(control, name) else { return }
        let before = String(describing: control.value ?? "")
        // SwiftUI can expose the switch itself inside a row with no value.
        // A setting changed for this game also gains a button to undo it.
        let undo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Back to "))
        let previous = undo.count
        action()
        rest(reconnect ? 14 : 1)   // ordinary Sunshine may restart the picture
        guard !app.staticTexts["The game is out of reach"].exists else { miss("the game was lost after changing \(name)"); return }
        guard control.exists else { miss("lost \(name) after changing it"); return }
        let after = String(describing: control.value ?? "")
        print("DIAL \(name): \(before), then \(after)")
        if before == after && undo.count <= previous { miss("\(name) didn't change") }
    }

    private func adjust(_ name: String, to position: CGFloat, reconnect: Bool = false) {
        let slider = name == "Bitrate"
            ? app.sliders.matching(NSPredicate(format: "label == %@ OR label == %@", name, "Maximum bitrate")).firstMatch
            : app.sliders[name].firstMatch
        change(slider, name, reconnect: reconnect) { slider.adjust(toNormalizedSliderPosition: position) }
    }

    private func changeSettings() {
        adjust("Bitrate", to: 0.1, reconnect: true)
        adjust("Frame rate", to: 0, reconnect: true)
        let hdr = app.switches["HDR"].firstMatch
        change(hdr, "HDR", reconnect: true) { hdr.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
        adjust("Volume", to: 0.6)
        let resolution = app.buttons["Resolution"].firstMatch
        change(resolution, "Resolution", reconnect: true) {
            resolution.tap()
            press("1080p")
        }
        adjust("Rumble", to: 0.4)
    }

    func testWalk() {
        continueAfterFailure = true
        let folds = FileManager.default.fileExists(atPath: folder.appending(path: "folds").path)

        part("first start")
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 4) { print("ALERT the local network, allowed"); allow.tap() }

        part("finding the PC")
        let pair = app.buttons["Pair"].firstMatch
        if !pair.waitForExistence(timeout: 40) {
            miss("the PC wasn't found by itself")
            ask("picture found")
            // The way for whoever has a network that doesn't let PCs announce themselves
            press("Enter its address")
            let field = app.textFields.firstMatch
            if field.waitForExistence(timeout: 10), let address = try? String(contentsOf: folder.appending(path: "address"), encoding: .utf8) {
                field.tap(); field.typeText(address.trimmingCharacters(in: .whitespacesAndNewlines))
                press("Add")
            }
            guard pair.waitForExistence(timeout: 30) else { miss("the PC can't be reached"); return finish() }
        }
        ask("picture found")

        part("pairing")
        press("Pair")
        rest(3)
        let digits = app.staticTexts.allElementsBoundByIndex.filter { $0.label.count == 1 && $0.label.first!.isNumber }.sorted { $0.frame.minX < $1.frame.minX }.map(\.label).joined()
        if digits.count == 4 { ask("pin \(digits)") } else { miss("the PIN reads \(digits)") }
        let desktop = app.buttons["Desktop"].firstMatch
        guard desktop.waitForExistence(timeout: 30) else { miss("no games after pairing"); return finish() }
        rest(2)
        ask("picture paired")

        part("a game")
        guard press("Play") else { return finish() }
        rest(25)
        ask("picture game")
        guard openMenu() else { return finish() }
        ask("picture menu")

        part("changing game settings")
        changeSettings()
        ask("picture changed")

        if folds {
            picture.tap()
            part("folding and unfolding")
            for step in ["open", "hinge 110", "open", "close", "open"] { ask("fold \(step)"); rest(8) }
            ask("picture unfolded")
            guard openMenu() else { return finish() }
        }

        part("leaving the game")
        press("Leave")
        rest(8)

        part("the report")
        if press("About this device") {
            rest(3)
            let report = app.buttons["Read the report"].firstMatch
            for _ in 1...5 where !report.exists || !report.isHittable { app.swipeUp() }
            guard press("Read the report") else { return finish() }
            rest(4)
            ask("picture report")
            // The Duo has it beside the page, not in a bar
            let back = [app.buttons["BackButton"].firstMatch, app.buttons["Back"].firstMatch, app.navigationBars.buttons.firstMatch].first { $0.exists }
            if let back { back.tap() } else { miss("no way back from the report") }
            press("Done")
        }

        part("in the background")
        XCUIDevice.shared.press(.home)
        rest(30)
        part("back again")
        app.activate()
        rest(15)
        ask("picture back")

        part("five idle minutes")
        rest(300)
        // What can be seen, not `app.state`: on the iPad's simulator that says otherwise while the app is plainly on the screen
        if !app.buttons["About this device"].firstMatch.isHittable { miss("the app wasn't open any more") }
        ask("picture idle")
        part("the app is closed")
        app.terminate()
        rest(5)
        finish()
    }

    private func finish() {
        add(missed.isEmpty ? "nothing" : missed.joined(separator: "\n"), to: "missed")
        XCTAssert(missed.isEmpty, missed.joined(separator: "; "))
    }
}
