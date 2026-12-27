import XCTest
@testable import CapCore

/// Nights when bedtime is after midnight.
final class BedtimeTests: XCTestCase {
    private var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }()
    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    private func done(_ sessions: [Date], at now: Date) -> Bool { CapDay.did(sessions, on: CapDay.of(now, cal), cal) }

    func testSessionAcrossMidnightLeavesTheNextEveningFree() {
        let friday = at(12, 4, 23, 55)                              // ends 12:05 AM Saturday
        XCTAssertTrue(done([friday], at: at(12, 5, 0, 30)))
        XCTAssertFalse(done([friday], at: at(12, 5, 20)))
    }
    func testOneInTheMorningCountsForTheNightBefore() {
        let late = at(12, 5, 1)
        XCTAssertTrue(CapDay.did([late], on: CapDay.of(at(12, 4, 20), cal), cal))
        XCTAssertFalse(done([late], at: at(12, 5, 20)))
        XCTAssertFalse(done([late], at: at(12, 5, 7)))
    }
    func testTwoSessionsAroundFourInTheMorningStillAsk() {
        XCTAssertTrue(CapDay.isRepeat([at(12, 5, 3, 30)], at: at(12, 5, 5), cal))
        XCTAssertFalse(CapDay.isRepeat([at(12, 5, 1)], at: at(12, 5, 20), cal))
        XCTAssertFalse(CapDay.isRepeat([at(12, 4, 23, 55)], at: at(12, 5, 8), cal))
    }
    /// Any session, any later moment, all year including clock changes: "done" exactly when no 4 AM
    /// lies between them.
    func testDoneLastsExactlyUntilFourInTheMorning() {
        var r = SeededRandom(seed: 3)
        for _ in 0..<20_000 {
            let s = at(1, 1, 0).addingTimeInterval(Double(r.next() % (365 * 86_400)))
            let now = s.addingTimeInterval(Double(r.next() % (2 * 86_400)))
            let turn = CapDay.nextTurnover(after: s, cal)
            XCTAssertEqual(cal.component(.hour, from: turn), 4)
            XCTAssertEqual(done([s], at: now), now < turn, "session \(s), now \(now)")
        }
    }
}
