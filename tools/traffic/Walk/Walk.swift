import XCTest

/// Goes through DuoLight as a user will, on a simulator: first start, finding the PC, pairing, a game, the dials, folding,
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

    /// The buttons over a game show for only a few seconds after a touch.
    private func overGame(_ name: String) {
        for _ in 1...6 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).tap()
            let button = app.buttons[name].firstMatch
            if button.waitForExistence(timeout: 2) { button.tap(); return }
        }
        miss("no button \(name) over the game")
    }

    private func turn(_ dial: String, by distance: CGFloat) {
        // Turning one that is already chosen can open its finer settings instead
        let back = app.buttons["Back to all dials"].firstMatch
        if back.exists { back.tap(); rest(2) }
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", dial)).allElementsBoundByIndex
        guard let face = all.filter({ $0.exists }).max(by: { $0.frame.height < $1.frame.height }), face.frame.height > 50 else { miss("no dial \(dial)"); return }
        let before = face.value as? String ?? "?"
        let middle = face.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        middle.press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: distance)))
        rest(14)   // with ordinary Sunshine most changes start the picture anew
        print("DIAL \(dial): \(before), then \(face.exists ? face.value as? String ?? "?" : "out of sight")")
        if app.staticTexts["The game is out of reach"].exists { miss("the game was lost after turning \(dial)") }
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
        if !desktop.waitForExistence(timeout: 30) { miss("no games after pairing") }
        rest(2)
        ask("picture paired")

        part("a game")
        press("Play")
        rest(25)
        ask("picture game")
        overGame("Tune")
        rest(2)
        ask("picture dials")

        part("changing dials")
        for (dial, distance) in [("Detail", CGFloat(60)), ("Sharpness", 40), ("Motion", 50), ("Colour", -40), ("Sound", 30), ("Controller", 30)] { turn(dial, by: distance) }
        ask("picture changed")

        if folds {
            part("folding and unfolding")
            for step in ["open", "hinge 110", "open", "close", "open"] { ask("fold \(step)"); rest(8) }
            ask("picture unfolded")
        }

        part("leaving the game")
        if app.buttons["Leave"].firstMatch.exists { app.buttons["Leave"].firstMatch.tap() } else { overGame("Leave") }
        rest(8)

        part("the report")
        if press("About this device") {
            rest(3)
            let report = app.buttons["Read the report"].firstMatch
            for _ in 1...5 where !report.isHittable { app.swipeUp() }
            press("Read the report")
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
