import XCTest
@testable import DuoCore

final class TypingTests: XCTestCase {
    func testWhatAUSKeyboardHasGoesAsKeys() {
        var typing = Typing()
        XCTAssertEqual(typing.type("aZ1!"), [.key(0x41, []), .key(0x5A, [.shift]), .key(0x31, []), .key(0x31, [.shift])])
        XCTAssertEqual(typing.type("; :'\"\\|\n"), [.key(0xBA, []), .key(0x20, []), .key(0xBA, [.shift]), .key(0xDE, []), .key(0xDE, [.shift]), .key(0xDC, []), .key(0xDC, [.shift]), .key(0x0D, [])])
        XCTAssertEqual(typing.type(")(~?"), [.key(0x30, [.shift]), .key(0x39, [.shift]), .key(0xC0, [.shift]), .key(0xBF, [.shift])])
        for code in 33...126 { XCTAssertNotNil(Typing.key(for: Character(UnicodeScalar(UInt8(code)))), "\(code)") }
    }

    func testEverythingElseGoesAsText() {
        var typing = Typing()
        XCTAssertEqual(typing.type("aé€b"), [.key(0x41, []), .text("é€"), .key(0x42, [])])
        XCTAssertEqual(typing.type("🎮"), [.text("🎮")])
    }

    func testModifiersStayOnForOneKey() {
        var typing = Typing()
        typing.toggle(.control); typing.toggle(.alt)
        XCTAssertEqual(typing.press(.delete), [.key(0x2E, [.control, .alt])])
        XCTAssertEqual(typing.held, [])
        typing.toggle(.shift)
        XCTAssertEqual(typing.type("ab"), [.key(0x41, [.shift]), .key(0x42, [])])
        typing.toggle(.control); typing.toggle(.control)
        XCTAssertEqual(typing.press(.escape), [.key(0x1B, [])])
        typing.toggle(.control); typing.clear()
        XCTAssertEqual(typing.press(.up), [.key(0x26, [])])
    }
}

final class TrackpadTests: XCTestCase {
    func testATapClicksAndTwoFingersClickRight() {
        var pad = Trackpad()
        XCTAssertEqual(pad.see([1: [10, 10]], at: 0), [])
        XCTAssertEqual(pad.see([1: [12, 11]], at: 0.05), [], "a little wandering is still a tap")
        XCTAssertEqual(pad.see([:], at: 0.1), [.click(right: false)])
        XCTAssertEqual(pad.see([1: [10, 10]], at: 1), [])
        XCTAssertEqual(pad.see([1: [10, 10], 2: [60, 10]], at: 1.02), [])
        XCTAssertEqual(pad.see([2: [60, 10]], at: 1.1), [])
        XCTAssertEqual(pad.see([:], at: 1.12), [.click(right: true)])
    }

    func testOneFingerMovesAndTwoScroll() {
        var pad = Trackpad()
        _ = pad.see([1: [0, 0]], at: 0)
        XCTAssertEqual(pad.see([1: [20, 10]], at: 0.05), [.move(36, 18)])
        XCTAssertEqual(pad.see([:], at: 0.1), [], "no click after a move")
        _ = pad.see([1: [0, 0], 2: [50, 0]], at: 1)
        XCTAssertEqual(pad.see([1: [0, 20], 2: [50, 20]], at: 1.05), [.scroll(60)])
        XCTAssertEqual(pad.see([1: [0, 40]], at: 1.1), [], "the finger that stays doesn't move the pointer")
        XCTAssertEqual(pad.see([:], at: 1.2), [])
    }

    func testAFingerThatRestsHoldsTheButton() {
        var pad = Trackpad()
        _ = pad.see([1: [0, 0]], at: 0)
        XCTAssertEqual(pad.rest(at: 0.2), [])
        XCTAssertEqual(pad.rest(at: 0.5), [.press])
        XCTAssertEqual(pad.rest(at: 0.6), [])
        XCTAssertEqual(pad.see([1: [20, 0]], at: 0.7), [.move(36, 0)])
        XCTAssertEqual(pad.see([:], at: 0.8), [.release])
        _ = pad.see([1: [0, 0]], at: 2)
        _ = pad.rest(at: 2.5)
        XCTAssertEqual(pad.cancel(), [.release], "nothing stays held")
        XCTAssertEqual(pad.cancel(), [])
    }

    func testARestingFingerThatAlreadyMovedDoesNotHold() {
        var pad = Trackpad()
        _ = pad.see([1: [0, 0]], at: 0)
        _ = pad.see([1: [30, 0]], at: 0.1)
        XCTAssertEqual(pad.rest(at: 1), [])
    }
}

final class EnlargementTests: XCTestCase {
    func testEveryScreenOfOneShapeHasTheSameRoom() {
        XCTAssertEqual(DisplayMode.enlargement(width: 1920, height: 1080), 1.4, accuracy: 0.001)
        for short in [720.0, 1080, 2160] {
            let by = DisplayMode.enlargement(width: short * 16 / 9, height: short)
            XCTAssertEqual(short * 16 / 9 / by, 1371.4, accuracy: 0.1)
        }
    }
}
