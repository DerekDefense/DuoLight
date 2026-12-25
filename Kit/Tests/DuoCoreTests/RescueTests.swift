import Foundation
import XCTest
@testable import DuoCore

/// What the player decides when things go wrong, without a screen or a PC.
final class RescueTests: XCTestCase {
    private var ability: Ability { var a = Ability(); a.pixels = Size(2670, 1878); a.hertz = 120; a.hdr = true; a.av1 = true; a.hevcFullColour = true; a.pyrowave = true; return a }
    private var pc: PCInfo { var p = PCInfo(); p.codecs = -1; p.duoShine = 1; return p }

    func testNoPictureStepsBackOneThingAtATimeAndSaysWhy() {
        var setup = Setup.standard(for: .inner), rescue = Rescue()
        setup[.codec] = .choice("pyrowave")
        var plan = rescue.plan(setup, ability: ability, pc: pc)
        XCTAssertTrue(plan.fullColour && plan.hdr && plan.codec == .pyrowave)
        func fails() -> Rescue.Step { rescue.next(after: plan, sawPicture: false, reached: true, final: false) }

        XCTAssertEqual(fails(), .less("Trying without 4:4:4")); plan = rescue.plan(setup, ability: ability, pc: pc)
        XCTAssertFalse(plan.fullColour); XCTAssertEqual(plan.codec, .pyrowave); XCTAssertNotNil(plan.notes[.fullColour])
        XCTAssertEqual(fails(), .less("Trying HEVC")); plan = rescue.plan(setup, ability: ability, pc: pc)
        XCTAssertEqual(plan.codec, .hevc); XCTAssertNotNil(plan.notes[.codec])
        XCTAssertEqual(fails(), .less("Trying ordinary colour")); plan = rescue.plan(setup, ability: ability, pc: pc)
        XCTAssertFalse(plan.hdr || plan.tenBit); XCTAssertNotNil(plan.notes[.hdr])
        XCTAssertEqual(fails(), .giveUp)

        rescue.chosen(.codec)
        XCTAssertEqual(rescue.plan(setup, ability: ability, pc: pc).codec, .pyrowave)
    }

    func testALostConnectionIsTriedAgainAndBlamesNothing() {
        let setup = Setup.standard(for: .inner)
        var rescue = Rescue()
        let plan = rescue.plan(setup, ability: ability, pc: pc)
        XCTAssertEqual(rescue.next(after: plan, sawPicture: true, reached: true, final: false), .again("Finding the PC again", after: 1))
        for wait in [2.0, 3] { XCTAssertEqual(rescue.next(after: plan, sawPicture: false, reached: false, final: false), .again("Finding the PC again", after: wait)) }
        XCTAssertEqual(rescue.next(after: plan, sawPicture: false, reached: false, final: false), .giveUp)
        XCTAssertTrue(rescue.left.isEmpty)
        rescue.settled()
        XCTAssertEqual(rescue.next(after: plan, sawPicture: true, reached: true, final: false), .again("Finding the PC again", after: 1))
        XCTAssertEqual(rescue.next(after: plan, sawPicture: true, reached: true, final: true), .giveUp)
    }

    func testAPCThatDoesntAnswerIsntBlamedOnThePicture() {
        var rescue = Rescue()
        let plan = rescue.plan(.standard(for: .inner), ability: ability, pc: pc)
        XCTAssertEqual(rescue.next(after: plan, sawPicture: false, reached: false, final: false), .giveUp)
        XCTAssertTrue(rescue.left.isEmpty)
    }

    func testArrivingButNeverShownIsNoticed() {
        var vigil = Vigil(patience: 4), t = 0.0
        while t < 3.9 { XCTAssertFalse(vigil.isStuck(arrived: Int(t * 120), decoded: 0, at: t)); t += 0.25 }
        XCTAssertTrue(vigil.isStuck(arrived: 500, decoded: 0, at: 4.25))
        // One that works, stops being put together, and one that simply has nothing to say.
        vigil = Vigil(patience: 4)
        for i in 0..<80 { XCTAssertFalse(vigil.isStuck(arrived: i * 30, decoded: i * 30, at: Double(i) / 4)) }
        for i in 80..<96 { XCTAssertEqual(vigil.isStuck(arrived: i * 30, decoded: 79 * 30, at: Double(i) / 4), i == 95) }
        vigil = Vigil(patience: 4)
        for i in 0..<80 { XCTAssertFalse(vigil.isStuck(arrived: 5, decoded: 5, at: Double(i) / 4)) }
    }

    /// A PC that takes the call and then says nothing, as one does while a large game starts.
    func testCancelWorksWhileThePCIsSilent() throws {
        let listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        defer { close(listener) }
        var address = sockaddr_in(); address.sin_family = sa_family_t(AF_INET); address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(listener, $0, size); _ = listen(listener, 8); _ = getsockname(listener, $0, &size) } }
        let port = UInt16(bigEndian: address.sin_port)

        let identity = try XCTUnwrap(Identity.make())
        var pc = PC(id: "x", name: "x", address: "127.0.0.1", port: port); pc.certificate = identity.certificate
        let client = PCClient(pc, identity, securePort: port)
        var info = self.pc; info.securePort = port; info.paired = true
        for _ in 0..<2 {      // twice: the first must have let go of the engine
            final class Quiet: PictureSink, SoundSink { func start(codec: Codec, tenBit: Bool, fullColour: Bool, size: Size, fps: Int) -> Bool { true }; func take(_ frame: EncodedFrame) -> Bool { true }; func start(rate: Int, channels: Int) -> Bool { true }; func take(_ samples: UnsafePointer<Float>, frames: Int) {}; func stop() {} }
            let quiet = Quiet(), stream = GameStream(plan: Rescue().plan(.standard(for: .inner), ability: ability, pc: info), picture: quiet, sound: quiet, controller: nil) { _ in }
            let ended = expectation(description: "ended"), asked = info
            DispatchQueue(label: "Stream").async { do { XCTAssertFalse(stream.launched); try stream.start(client, info: asked, game: Game(id: 1, name: "x")); XCTFail("it can't have started") } catch { XCTAssertFalse(stream.launched, "a PC that says nothing hasn't started a game") }; stream.stop(); ended.fulfill() }
            Thread.sleep(forTimeInterval: 0.4)
            let begun = Date()
            stream.cancel()
            XCTAssertLessThan(Date().timeIntervalSince(begun), 0.05, "cancel itself doesn't wait")
            wait(for: [ended], timeout: 2)
        }
    }
}
