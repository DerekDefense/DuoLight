import CEngine
import XCTest
@testable import DuoCore

/// Changes to a running stream, with a PC that answers, doesn't, or says no.
final class ChangesTests: XCTestCase {
    private func plan(_ codec: String = "hevc", _ megabits: Double = 100) -> Plan {
        var setup = Setup.standard(for: .iPad), ability = Ability(), pc = PCInfo()
        ability.pixels = Size(2420, 1668); ability.av1 = true; ability.pyrowave = true; ability.hdr = true
        pc.codecs = -1; pc.duoShine = 1
        setup[.codec] = .choice(codec); setup[.megabits] = .number(megabits); setup[.fullColour] = .flag(false)
        return Plan(setup, ability: ability, pc: pc)
    }
    private func stream(_ p: Plan) -> ShineStatus.Stream {
        ShineStatus.Stream(width: p.size.width, height: p.size.height, fps: p.fps, kilobits: p.megabits * 1000, protection: p.protection,
                           codec: p.codec.rawValue, encoder: "x", hdr: p.hdr, bits: p.tenBit ? 10 : 8, fullColour: p.fullColour)
    }
    func testQuickTurnsSendOnlyTheLast() {
        var changes = Changes(plan())
        XCTAssertEqual(changes.next(plan(), now: 0), .nothing)
        XCTAssertEqual(changes.next(plan("hevc", 150), now: 0), .send(plan("hevc", 150)))
        XCTAssertEqual(changes.next(plan("hevc", 200), now: 0.1), .nothing)
        XCTAssertEqual(changes.next(plan("hevc", 300), now: 0.2), .nothing)
        changes.answered(now: 0.3)
        XCTAssertTrue(changes.isOpen)
        XCTAssertEqual(changes.next(plan("hevc", 300), now: 0.3), .send(plan("hevc", 300)))
        changes.answered(now: 0.4)
        XCTAssertEqual(changes.next(plan("hevc", 300), now: 0.4), .nothing); XCTAssertFalse(changes.isOpen)
    }

    func testALostAnswerThatDidArrive() {
        var changes = Changes(plan())
        _ = changes.next(plan("hevc", 200), now: 0)
        changes.missed(now: 4)
        XCTAssertEqual(changes.asked, plan("hevc", 200))
        XCTAssertEqual(changes.next(plan("hevc", 200), now: 4.2), .nothing)
        XCTAssertEqual(changes.next(plan("hevc", 200), now: 4.5), .ask)
        changes.found(stream(plan("hevc", 200)), wanted: plan("hevc", 200), now: 4.6)
        XCTAssertEqual(changes.next(plan("hevc", 200), now: 5), .nothing); XCTAssertFalse(changes.isOpen)
    }

    func testALostAnswerThatDidntArriveIsSentAgain() {
        var changes = Changes(plan())
        let wanted = plan("hevc", 200)
        _ = changes.next(wanted, now: 0)
        changes.missed(now: 4)
        XCTAssertEqual(changes.next(wanted, now: 4.5), .ask)
        // The question gets no answer either, so it waits longer each time.
        changes.missed(now: 8)
        XCTAssertEqual(changes.next(wanted, now: 9.9), .nothing); XCTAssertEqual(changes.next(wanted, now: 10), .ask)
        changes.missed(now: 14)
        XCTAssertEqual(changes.next(wanted, now: 18.9), .nothing); XCTAssertEqual(changes.next(wanted, now: 19), .ask)
        changes.missed(now: 23)
        XCTAssertEqual(changes.next(wanted, now: 28), .ask)
        changes.found(stream(plan()), wanted: wanted, now: 28.1)
        XCTAssertEqual(changes.next(wanted, now: 28.1), .send(wanted))
    }

    func testTurningBackWhileOneIsUnsure() {
        var changes = Changes(plan())
        _ = changes.next(plan("hevc", 200), now: 0)
        changes.missed(now: 4)
        XCTAssertEqual(changes.next(plan(), now: 4.1), .nothing)
        XCTAssertEqual(changes.next(plan(), now: 4.5), .ask)
        // The PC did take it, so the start value has to be sent.
        changes.found(stream(plan("hevc", 200)), wanted: plan(), now: 4.6)
        XCTAssertEqual(changes.next(plan(), now: 4.6), .send(plan()))
    }

    func testACodecWaitsUntilTheLastOneHasShown() {
        var changes = Changes(plan())
        _ = changes.next(plan("av1"), now: 0)
        changes.answered(now: 0.1)
        // Pictures of the old codec that are still coming don't count.
        changes.saw(.hevc); changes.saw(nil)
        XCTAssertEqual(changes.next(plan("pyrowave"), now: 0.7), .nothing)
        changes.saw(.av1)
        XCTAssertEqual(changes.next(plan("pyrowave"), now: 1), .send(plan("pyrowave")))
    }

    func testACodecThatNeverShows() {
        var changes = Changes(plan())
        _ = changes.next(plan("av1"), now: 0)
        changes.answered(now: 0)
        XCTAssertEqual(changes.next(plan("av1"), now: 0.7), .nothing)
        XCTAssertEqual(changes.next(plan("av1"), now: 0.8), .keyFrame)
        XCTAssertEqual(changes.next(plan("av1"), now: 1.4), .nothing)
        XCTAssertEqual(changes.next(plan("av1"), now: 1.5), .again(plan("av1")))
        changes.answered(now: 1.6)
        XCTAssertEqual(changes.next(plan("av1"), now: 5.9), .nothing)
        XCTAssertEqual(changes.next(plan("av1"), now: 6), .restart)
    }

    func testTurningBackFromACodecThatDoesntShow() {
        var changes = Changes(plan("pyrowave"))
        _ = changes.next(plan("hevc"), now: 0)
        changes.answered(now: 0)
        XCTAssertEqual(changes.next(plan("hevc"), now: 0.8), .keyFrame)
        XCTAssertEqual(changes.next(plan("pyrowave"), now: 1), .nothing)
        XCTAssertEqual(changes.next(plan("pyrowave"), now: 1.5), .again(plan("pyrowave")))
        changes.answered(now: 1.6)
        XCTAssertEqual(changes.next(plan("pyrowave"), now: 20), .nothing); XCTAssertFalse(changes.isOpen)
    }

    func testAnotherChoiceAfterTheReminder() {
        var changes = Changes(plan("pyrowave"))
        _ = changes.next(plan("hevc"), now: 0)
        changes.answered(now: 0)
        XCTAssertEqual(changes.next(plan("hevc"), now: 1.5), .again(plan("hevc")))
        changes.answered(now: 1.6)
        XCTAssertEqual(changes.next(plan("av1"), now: 3), .send(plan("av1")))
        changes.answered(now: 3.1)
        // It has its own time to show.
        XCTAssertEqual(changes.next(plan("av1"), now: 3.8), .nothing)
        XCTAssertEqual(changes.next(plan("av1"), now: 4), .keyFrame)
        changes.saw(.av1)
        XCTAssertEqual(changes.next(plan("av1"), now: 20), .nothing); XCTAssertFalse(changes.isOpen)
    }

    /// The old decoder may hand on a picture after the new codec has begun to arrive.
    func testOnlyAPictureInTheNewCodecCounts() {
        let figures = Figures()
        func arrive(_ number: Int, at: UInt64, _ codec: Codec) {
            var unit = DECODE_UNIT()
            unit.frameNumber = Int32(number); unit.receiveTimeUs = at; unit.enqueueTimeUs = at
            figures.arrived(EncodedFrame(unit, codec: codec), codec: codec)
        }
        func codec() -> Codec? { figures.read(now: 2000, roundTrip: nil).decodedCodec }
        figures.began(codec: .pyrowave, tenBit: false, fullColour: false)
        XCTAssertNil(codec())
        arrive(1, at: 1000, .pyrowave); figures.decoded(arrived: 1000, ready: 1001)
        XCTAssertEqual(codec(), .pyrowave)
        arrive(2, at: 1100, .pyrowave)
        figures.began(codec: .hevc, tenBit: false, fullColour: false)
        arrive(3, at: 1200, .hevc)
        figures.decoded(arrived: 1100, ready: 1201)
        XCTAssertNil(codec())
        figures.decoded(arrived: 1200, ready: 1300)
        XCTAssertEqual(codec(), .hevc)
    }

    /// The screen's brightness goes by it. After a loss or another bitrate, a key frame comes whose headers the decoder already knows.
    func testAKeyFrameDoesNotEndHDR() throws {
        let figures = Figures()
        func picture() -> PictureFacts? { figures.read(now: 2000, roundTrip: nil).picture }
        let sps = "4201010408000003009c08000003000096900029c400eb3bb6cb2b349265780b4040000003004000000782"
        let sets: [[UInt8]] = [[0x40, 1, 0x0c], stride(from: 0, to: sps.count, by: 2).map { UInt8(sps.dropFirst($0).prefix(2), radix: 16)! }, [0x44, 1, 0xc1]]
        let bytes: [UInt8] = (sets + [[0x26, 1, 0xaf, 9]]).flatMap { [0, 0, 0, 1] + $0 }
        func arrive(_ number: Int) throws {
            let frame = try XCTUnwrap(bytes.withUnsafeBytes { EncodedFrame(clip: $0, number: number, isKey: true, hdr: true, codec: .hevc, fps: 120) })
            XCTAssertEqual(frame.parameterSets, sets)
            figures.arrived(frame, codec: .hevc)
        }
        figures.began(codec: .hevc, tenBit: true, fullColour: false)
        try arrive(1)
        XCTAssertEqual(picture()?.hdr, false)       // nobody has said it yet
        var seen = try XCTUnwrap(picture()); seen.transfer = 16
        figures.seen(seen)
        try arrive(2)
        XCTAssertEqual(picture(), seen)
        // Nor does going over to PyroWave, before its first frame says so.
        figures.began(codec: .pyrowave, tenBit: true, fullColour: true)
        XCTAssertEqual(picture()?.hdr, true)
        // The decoder has the last word.
        seen.transfer = 1; figures.seen(seen)
        try arrive(3)
        XCTAssertEqual(picture()?.hdr, false)
    }

    func testARefusalGoesBackToTheCodecBefore() {
        var changes = Changes(plan())
        _ = changes.next(plan("av1", 200), now: 0)
        // While it is on its way, what the PC refuses can't be this one.
        XCTAssertNil(changes.refused())
        changes.answered(now: 0.1)
        XCTAssertEqual(changes.refused(), plan("av1", 200))
        XCTAssertEqual(changes.asked, plan("hevc", 200)); XCTAssertFalse(changes.isOpen)
    }

    func testWhatWasUnderWayWithoutANetworkIsAskedAbout() {
        var changes = Changes(plan())
        changes.lost(now: 0)
        XCTAssertFalse(changes.isOpen)
        _ = changes.next(plan("av1"), now: 1)
        changes.answered(now: 1.1)
        changes.lost(now: 2)
        XCTAssertEqual(changes.next(plan("av1"), now: 20), .ask)
        changes.found(stream(plan("av1")), wanted: plan("av1"), now: 20.1)
        changes.saw(.av1)
        XCTAssertFalse(changes.isOpen)
    }
}
