import XCTest
@testable import CapCore

/// Conversations recorded from the real cap (firmware 71) and from Revian's own app. These pin the
/// protocol; everything about behaviour over time is in ScenesTests.
final class RecordedTests: XCTestCase {
    /// Captured from the real cap on 2026-12-26.
    func testRealChallengeIsAnsweredImmediately() {
        var e = CapEngine()
        let now = Date()
        XCTAssertEqual(e.connected(now: now), [])
        let real = Data([0x43, 0x7C, 0xC6, 0x83, 0x38, 0, 0, 4, 0xFC, 0x0F, 0xE7, 0x57, 0x59, 0x88])
        XCTAssertEqual(CapMessage(real), .challenge([0x7C, 0xC6, 0x83, 0x38], remaining: 0, status: 4))
        XCTAssertEqual(e.received(real, now: now), [.write(CapProtocol.authReply(challenge: [0x7C, 0xC6, 0x83, 0x38]))])
    }

    func testRealReadingsAfterLoginStartTheSession() {
        var e = CapEngine()
        let now = Date()
        _ = e.requestStart(now: now)
        _ = e.connected(now: now)
        _ = e.received(Data([0x43, 0x83, 0x90, 0x7C, 0x6D, 0, 0, 4, 0xFC, 0x0F, 0xE7, 0x57, 0x59, 0x88]), now: now)
        for m: [UInt8] in [[0x52, 0, 0], [0x42, 1, 0], [0x46, 0, 0x71]] { XCTAssertEqual(e.received(Data(m), now: now), []) }
        XCTAssertEqual(e.received(Data([0x4F, 1]), now: now), [.write(Data("D\(CapProtocol.stamp(now))".utf8))])
        XCTAssertEqual(e.phase, .starting)
        XCTAssertEqual(e.battery, 100)
        XCTAssertEqual(e.firmware, 71)
    }

    /// Replays what the real cap sent in that run.
    func testRealTakeover() {
        var e = CapEngine(); let now = Date()
        _ = e.requestStart(now: now)
        _ = e.connected(now: now)
        _ = e.received(Data([0x43, 0xB7, 0x44, 0x48, 0xBA, 0x49, 0, 9, 0xFC, 0x0F, 0xE7, 0x57, 0x59, 0x88]), now: now)
        for m: [UInt8] in [[0x52, 4, 0x90], [0x42, 1, 0], [0x46, 0, 0x71]] { _ = e.received(Data(m), now: now) }
        XCTAssertEqual(e.received(Data([0x4F, 1]), now: now), [.write(Data("T600".utf8))])
        XCTAssertEqual(e.received(Data([0x41, 5]), now: now), [.write(Data("SS".utf8))])
        XCTAssertEqual(e.received(Data([0x52, 6, 0]), now: now + 2), [.started(stamp: nil)])
        XCTAssertEqual(e.phase, .running)
        for s in 3..<60 { XCTAssertEqual(e.tick(now: now + Double(s)), []) }
    }

    func testStartNeverLoops() {
        var e = CapEngine(); var now = Date(), sets = 0
        _ = e.requestStart(now: now)
        _ = e.connected(now: now)
        _ = e.received(Data([0x43, 1, 2, 3, 4, 0x49, 0, 9]), now: now)
        var queue = e.received(Data([0x4F, 1]), now: now)
        for _ in 0..<300 {   // a cap that accepts the length but never confirms starting
            for case let .write(d) in queue where d == Data("T600".utf8) { sets += 1; _ = e.received(Data([0x41, 5]), now: now) }
            now += 1; queue = e.tick(now: now)
        }
        XCTAssertLessThanOrEqual(sets, 2)
        XCTAssertEqual(e.phase, .ready)
    }

    /// Vectors produced by running the arithmetic decompiled from Revian's app (see NOTES.md).
    func testAuthMatchesRevian() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("auth-vectors.txt")
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertGreaterThan(lines.count, 500)
        for line in lines {
            let parts = line.split(separator: " ")
            let c = SimulatedCap.hex(String(parts[0]))
            XCTAssertEqual([UInt8](CapProtocol.authReply(challenge: c)), SimulatedCap.hex(String(parts[1])), "\(line)")
        }
    }
}

extension SimulatedCap { static func hex(_ s: String) -> [UInt8] { bcd(s) } }
