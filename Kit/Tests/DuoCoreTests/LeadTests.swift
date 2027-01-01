import XCTest
@testable import DuoCore

final class LeadTests: XCTestCase {
    /// A screen that shows what is handed over one after the other, `least` refreshes after its call at best. Every so often a picture is a refresh late.
    private func play(least: Int, lateEvery: Int, replaces: Bool = false, refreshes: Int = 120 * 60) -> (lead: Lead, usual: Double, skipped: Int, late: Int) {
        var lead = Lead(), line: [(call: Int, ready: Int)] = [], skipped = 0, late = 0, sum = 0, shown = 0
        for now in 0..<refreshes {
            // What was drawn is shown now, the oldest first, or only the newest.
            while let first = line.first, first.ready <= now {
                line.removeFirst()
                if replaces, let next = line.first, next.ready <= now { continue }
                let took = now - first.call
                if lead.shown(after: Double(took) * 8333 + 40, refresh: 8333) { late += 1 }
                if now > 1200 { sum += took; shown += 1 }
                break
            }
            if lead.skips(now: Double(now) / 120) { skipped += 1; continue }
            line.append((now, now + least + (lateEvery > 0 && now % lateEvery == lateEvery - 1 ? 1 : 0)))
        }
        return (lead, Double(sum) / Double(shown), skipped, late)
    }

    func testAScreenThatShowsThemAtOnce() {
        let all = play(least: 1, lateEvery: 0)
        XCTAssertEqual(all.lead.refreshes, 1); XCTAssertEqual(all.usual, 1); XCTAssertEqual(all.skipped, 0); XCTAssertEqual(all.late, 0)
    }

    /// Without leaving one out, all would be a refresh later for ever after the first late one.
    func testTheLineGetsShorterAgain() {
        for replaces in [false, true] {
            let all = play(least: 1, lateEvery: 1200, replaces: replaces)
            XCTAssertEqual(all.lead.refreshes, 1); XCTAssertLessThan(all.usual, 1.05)
            XCTAssertLessThanOrEqual(all.skipped, 7); XCTAssertLessThanOrEqual(all.late, 7)
        }
    }

    /// Where the system always takes two, trying mustn't cost much.
    func testAScreenThatNeedsTwo() {
        let all = play(least: 2, lateEvery: 0)
        XCTAssertEqual(all.lead.refreshes, 2); XCTAssertEqual(all.usual, 2); XCTAssertLessThanOrEqual(all.skipped, 8); XCTAssertEqual(all.late, 0)
    }
}
