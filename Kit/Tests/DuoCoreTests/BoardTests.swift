import CEngine
import Foundation
import XCTest
@testable import DuoCore

/// What the figures over the game say, and what they blame.
final class BoardTests: XCTestCase {
    private var plan: Plan { var p = Plan(); p.fps = 120; p.codec = .pyrowave; return p }
    /// A stream in which all is well.
    private func reading(_ change: (inout Figures.Reading) -> Void = { _ in }) -> Figures.Reading {
        var r = Figures.Reading()
        r.codec = .pyrowave; r.picture = PictureFacts(width: 2420, height: 1668, bits: 10, fullColour: true, transfer: 16)
        r.arrivingFPS = 120; r.madeFPS = 120; r.shownFPS = 119.6; r.megabits = 350; r.arrivedFrames = 100
        r.pc = 6; r.network = 3; r.gather = 5; r.decode = 3.4; r.screen = 9.6
        change(&r)
        return r
    }
    /// The same reading for so many seconds, and what is said at the end.
    private func said(_ judge: inout Judge, _ r: Figures.Reading, from: Double, for seconds: Double, plan: Plan? = nil) -> Verdict {
        for i in 0...Int(seconds * 4) { _ = judge.look(at: r, plan: plan ?? self.plan, now: from + Double(i) / 4) }
        return judge.verdict
    }

    func testEachKindOfTroubleIsFound() {
        let all: [(Verdict, Figures.Reading)] = [
            (.smooth, reading()),
            (.pc, reading { $0.madeFPS = 97; $0.arrivingFPS = 97; $0.shownFPS = 97; $0.pc = 10.2 }),
            (.lost, reading { $0.lostLately = 7; $0.arrivingFPS = 112; $0.shownFPS = 112 }),
            (.late, reading { $0.pauses = 4; $0.longestPause = 46 }),
            (.late, reading { $0.pauses = 1; $0.longestPause = 180 }),
            (.device, reading { $0.codec = .hevc; $0.decode = 11.8; $0.shownFPS = 84 }),
            (.device, reading { $0.work = 9; $0.decode = 9 }),
            (.hot, reading { $0.work = 9; $0.heat = .hot }),
            // The decoder is quick, and frames waited behind each other because they came together.
            (.smooth, reading { $0.work = 4.7; $0.decode = 11 }),
            (.late, reading { $0.shownFPS = 108; $0.passedLately[.network] = 20; $0.passedLately[.screen] = 4 }),
            (.device, reading { $0.shownFPS = 108; $0.passedLately[.network] = 4; $0.passedLately[.decoder] = 20 }),
            (.device, reading { $0.shownFPS = 60; $0.passedLately[.screen] = 119 }),
            // *Timing: Soonest* leaves frames out by itself. Heat alone is nobody's trouble.
            (.smooth, reading { $0.shownFPS = 100; $0.passedLately[.choice] = 40 }),
            (.smooth, reading { $0.heat = .critical }),
        ]
        for (verdict, r) in all { var judge = Judge(); XCTAssertEqual(said(&judge, r, from: 100, for: 5), verdict) }
    }

    func testNobodyIsBlamedForAGameThatDrawsLess() {
        for fps in [30.0, 45, 60, 100] {
            var judge = Judge()
            // The PC needs longer than a 120th of a second for each picture, and has more than that.
            let r = reading { $0.madeFPS = fps; $0.arrivingFPS = fps; $0.shownFPS = fps; $0.pc = min(700 / fps, 11) }
            XCTAssertEqual(said(&judge, r, from: 0, for: 20), .slowGame, "\(fps)")
        }
        // It stands still, as in some menus.
        var judge = Judge()
        XCTAssertEqual(said(&judge, reading { $0.madeFPS = 0; $0.arrivingFPS = 0; $0.shownFPS = 0 }, from: 0, for: 20), .smooth)
        XCTAssertNil(Verdict.slowGame.place); XCTAssertNil(Verdict.slowGame.words(device: "iPad", network: "Wi-Fi"))
    }

    func testDecodersThatWorkOnSeveralFramesMayTakeLonger() {
        var judge = Judge()
        XCTAssertEqual(said(&judge, reading { $0.codec = .hevc; $0.decode = 12 }, from: 0, for: 10), .smooth)
        XCTAssertEqual(said(&judge, reading { $0.lostLately = 1; $0.pauses = 1; $0.longestPause = 25 }, from: 11, for: 10), .smooth)
    }

    func testItTakesItsTime() {
        var judge = Judge()
        let bad = reading { $0.lostLately = 9 }, good = reading()
        // While the stream is young, and after each change.
        XCTAssertEqual(said(&judge, bad, from: 0, for: 2.5), .settling)
        XCTAssertEqual(said(&judge, good, from: 2.75, for: 1), .smooth)
        XCTAssertEqual(said(&judge, bad, from: 4, for: 0.75), .smooth)      // not long enough
        XCTAssertEqual(said(&judge, good, from: 5, for: 1), .smooth)
        XCTAssertEqual(said(&judge, bad, from: 6.25, for: 1), .lost)
        XCTAssertEqual(said(&judge, good, from: 7.5, for: 1.5), .lost)      // not taken back at once
        XCTAssertEqual(said(&judge, good, from: 9.25, for: 0.5), .smooth)
        var other = plan; other.megabits = 600
        XCTAssertEqual(said(&judge, bad, from: 10, for: 2.5, plan: other), .settling)
        other.notes[.hdr] = "words"
        XCTAssertEqual(said(&judge, bad, from: 12.75, for: 0.5, plan: other), .lost)      // words aren't a change
        // Something that comes and goes with every reading doesn't flicker.
        for i in 0..<40 { XCTAssertEqual(judge.look(at: i % 2 == 0 ? good : bad, plan: other, now: 20 + Double(i) / 4), .lost) }
    }

    func testThePartsAddUp() throws {
        XCTAssertEqual(Board.whole([6.4, 7.4, 13.4]), [7, 7, 13])
        XCTAssertEqual(Board.whole([0, 0.2, 0.2]), [0, 0, 0])
        for _ in 0..<500 {
            let parts = (0..<3).map { _ in Double.random(in: 0...30) }, whole = Board.whole(parts)
            XCTAssertEqual(whole.reduce(0, +), Int(parts.reduce(0, +).rounded()))
            for (a, b) in zip(parts, whole) { XCTAssertLessThan(abs(a - Double(b)), 1) }
        }
        let board = try XCTUnwrap(Board(reading(), plan: plan, verdict: .smooth, recent: RecentRate()))
        XCTAssertEqual([board.pc, board.network, board.device, board.delay], [6, 8, 13, 27])
        XCTAssertEqual(board.fps, 120); XCTAssertEqual(board.picture, "HDR 4:4:4"); XCTAssertEqual(board.codec, "PyroWave")
        XCTAssertNil(Board(Figures.Reading(), plan: plan, verdict: .smooth, recent: RecentRate()))
        XCTAssertNil(try XCTUnwrap(Board(reading { $0.pc = nil }, plan: plan, verdict: .smooth, recent: RecentRate())).pc)
    }

    func testTheGraphKeepsHalfAMinuteAndStandsOnItsRightEdge() {
        var recent = RecentRate()
        XCTAssertTrue(recent.line(top: 120).isEmpty)
        recent.add(120); recent.add(90)
        var line = recent.line(top: 120)
        XCTAssertEqual(line.last?.x, 1); XCTAssertEqual(line[0].x, 1 - 1.0 / 59, accuracy: 0.0001)
        XCTAssertEqual(line[0].y, 1, accuracy: 0.0001); XCTAssertEqual(line[1].y, 0.5, accuracy: 0.0001)
        for i in 0..<200 { recent.add(Double(i % 3) * 60) }
        line = recent.line(top: 120)
        XCTAssertEqual(line.count, 60); XCTAssertEqual(line[0].x, 0, accuracy: 0.0001)
        XCTAssertTrue(line.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
    }

    func testTheReportSaysWhyFramesWereSkippedAndWhatTheDecoderNeeds() {
        let figures = Figures()
        // Four frames come at once. The decoder needs 5 ms for each, and the last one waited for three others.
        for i in 0..<4 { figures.decoded(arrived: 1_000_000, ready: 1_005_000 + UInt64(i) * 5_000) }
        for _ in 0..<3 { figures.passed(.network, at: 1_021_000) }
        figures.passed(.decoder, at: 1_021_000)
        figures.shown(at: 1_022_000, decode: 20, wait: 2, late: true)
        figures.drew(at: 1_022_000, took: 3, waited: 1)
        figures.watch { (.warm, true) }
        var r = figures.read(now: 1_030_000, roundTrip: nil)
        XCTAssertEqual(r.work, 5, accuracy: 0.001); XCTAssertEqual(r.slowWork, 5, accuracy: 0.001); XCTAssertEqual(r.decode, 20, accuracy: 0.001)
        XCTAssertEqual(r.skippedFrames, 4); XCTAssertEqual(r.passedLately[.network], 3)
        XCTAssertTrue(r.playing.contains("4 skipped (3 came late, 1 decoded late), 0 dropped by the system, 1 drawn late"), r.playing)
        XCTAssertTrue(r.playing.contains("drawn in 3.0 of which 1.0 waiting)"), r.playing)
        XCTAssertTrue(r.playing.contains("The decoder needs 5.0 a frame, 5.0 at worst"), r.playing)
        XCTAssertTrue(r.playing.hasSuffix("Heat: warm, Low Power Mode"), r.playing)
        // Later the totals stay, and what is judged is gone.
        r = figures.read(now: 5_000_000, roundTrip: nil)
        XCTAssertEqual(r.skippedFrames, 4); XCTAssertEqual(r.passedLately.sum, 0); XCTAssertEqual(r.work, 0)
        XCTAssertEqual(Figures.Tally().words, "0 skipped")
        XCTAssertEqual(Verdict.hot.words(device: "iPhone", network: "Wi-Fi"), "iPhone is too hot for this"); XCTAssertEqual(Verdict.hot.place, .device)
    }

    func testTheNextStyle() {
        var style = FigureStyle.line, seen: [FigureStyle] = []
        for _ in 0..<4 { seen.append(style); style = style.tapped }
        XCTAssertEqual(seen, [.line, .card, .path, .line])
        XCTAssertEqual(FigureStyle.off.stepped(by: 1), .line); XCTAssertNil(FigureStyle.off.stepped(by: -1))
        XCTAssertEqual(FigureStyle.path.stepped(by: -1), .card); XCTAssertNil(FigureStyle.path.stepped(by: 1))
        XCTAssertEqual(FigureStyle(before: true), .line); XCTAssertEqual(FigureStyle(before: false), .off)
    }

    /// From the frames themselves: some are lost, one comes late, and then it is forgotten.
    func testWhatThePCMadeCountsTheLostOnesToo() {
        let figures = Figures()
        var at: UInt64 = 1_000_000
        for i in 1...240 {
            at += 8_333
            if i % 60 == 0 { continue }
            var unit = DECODE_UNIT()
            unit.frameNumber = Int32(i); unit.rtpTimestamp = UInt32(i * 750)
            unit.enqueueTimeUs = at + (i == 200 ? 50_000 : 0); unit.receiveTimeUs = unit.enqueueTimeUs
            figures.arrived(EncodedFrame(unit, codec: .pyrowave), codec: .pyrowave)
            figures.shown(at: at, decode: 1, wait: 1)
        }
        let r = figures.read(now: at, roundTrip: nil)
        XCTAssertEqual(r.madeFPS, 120, accuracy: 0.5)
        XCTAssertEqual(r.lostLately, 3)     // the last one isn't missed yet
        XCTAssertLessThan(r.arrivingFPS, 119)
        XCTAssertGreaterThan(r.shownLately, 110)
        XCTAssertEqual(r.pauses, 1)
        figures.forgetTroubles()
        let after = figures.read(now: at, roundTrip: nil)
        XCTAssertEqual(after.lostLately, 0); XCTAssertEqual(after.pauses, 0); XCTAssertEqual(after.lostFrames, 3)
    }
}
