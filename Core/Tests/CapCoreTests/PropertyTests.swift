import XCTest
@testable import CapCore

/// Property-based tests: generated input, rules that must always hold, and failures shrunk to the
/// shortest story that still breaks one. Run more with DAYS=20000 swift test.
final class PropertyTests: XCTestCase {
    private var runs: Int { ProcessInfo.processInfo.environment["DAYS"].flatMap(Int.init) ?? 1000 }

    enum Event: CustomStringConvertible {
        case start(World.Who), pause(World.Who), resume(World.Who), end(World.Who), relaunch(World.Who)
        case capOn, capOff, loseLink, inRange(Bool), recordTransfer(Bool), challenge(Bool), wait(Int)
        var description: String {
            switch self {
            case let .start(w): return "\(w) taps Start"
            case let .pause(w): return "\(w) taps Pause"
            case let .resume(w): return "\(w) taps Resume"
            case let .end(w): return "\(w) taps End"
            case let .relaunch(w): return "\(w)'s app is killed and reopened"
            case .capOn: return "cap on"
            case .capOff: return "cap off"
            case .loseLink: return "link drops"
            case let .inRange(b): return b ? "phones in range" : "phones out of range"
            case let .recordTransfer(b): return "record transfer \(b ? "works" : "fails")"
            case let .challenge(b): return "cap \(b ? "asks for" : "skips") the login"
            case let .wait(s): return "wait \(s)s"
            }
        }
        static func random(_ r: inout SeededRandom) -> [Event] {
            let who: World.Who = r.chance(0.5) ? .alex : .sam
            let event: Event
            switch r.next() % 16 {
            case 0...3: event = .start(who)
            case 4: event = .pause(who)
            case 5: event = .resume(who)
            case 6: event = .end(who)
            case 7, 8: event = .capOff
            case 9, 10: event = .capOn
            case 11: event = .loseLink
            case 12: event = .relaunch(who)
            case 13: event = .inRange(r.chance(0.6))
            case 14: event = .recordTransfer(r.chance(0.6))
            default: event = .challenge(r.chance(0.6))
            }
            return [event, .wait([1, 2, 4, 10, 25, 70, 200, 610][Int(r.next() % 8)])]
        }
    }

    struct Day { var seed: UInt64; var deafness: Double; var oldFirmware: Bool; var events: [Event] }

    private func day(_ seed: UInt64) -> Day {
        var r = SeededRandom(seed: seed)
        return Day(seed: seed, deafness: r.chance(0.4) ? 0.08 : 0, oldFirmware: r.chance(0.2),
                   events: (0..<40).flatMap { _ in Event.random(&r) })
    }

    /// Plays a day, then checks both people can still have a full session. Returns the broken rule.
    private func play(_ day: Day) -> String? {
        let w = World()
        w.rng = SeededRandom(seed: day.seed)
        w.deafness = day.deafness
        w.cap.announcesPairing = day.oldFirmware
        w.capOn()
        for e in day.events {
            switch e {
            case let .start(p): w.start(p)
            case let .pause(p): w.pause(p)
            case let .resume(p): w.resume(p)
            case let .end(p): w.end(p)
            case let .relaunch(p): w.relaunch(p)
            case .capOn: w.capOn()
            case .capOff: w.capOff()
            case .loseLink: w.losesLink()
            case let .inRange(b): w.inRange = b; if !b { w.losesLink() }
            case let .recordTransfer(b): w.cap.dropsRecordTransfer = !b
            case let .challenge(b): w.cap.skipsChallenge = !b
            case let .wait(s): w.wait(s)
            }
            if let broken = w.broken { return broken }
        }
        w.deafness = 0; w.inRange = true; w.cap.dropsRecordTransfer = false
        for p in World.Who.allCases {
            w.end(.alex); w.end(.sam); w.capOff(); w.wait(5); w.capOn(); w.wait(5)
            let before = w.count(p)
            w.start(p); w.wait(25)
            if w.phase(p) != .running, w.count(p) == before { w.start(p); w.wait(25) }   // told an earlier one had finished
            w.wait(650)
            if let broken = w.broken { return broken }
            if w.count(p) <= before { return "\(p) could not finish a session afterwards" }
        }
        return nil
    }

    private func shrink(_ failing: Day) -> Day {
        var best = failing, chunk = max(1, best.events.count / 2)
        while true {
            var i = 0, smaller = false
            while i < best.events.count {
                var candidate = best
                candidate.events.removeSubrange(i..<min(i + chunk, best.events.count))
                if play(candidate) != nil { best = candidate; smaller = true } else { i += chunk }
            }
            if chunk == 1, !smaller { break }
            chunk = max(1, chunk / 2)
        }
        for i in best.events.indices {
            guard case let .wait(s) = best.events[i] else { continue }
            for shorter in [1, 2, 4, 10, 25, 70, 200] where shorter < s {
                var candidate = best
                candidate.events[i] = .wait(shorter)
                if play(candidate) != nil { best = candidate; break }
            }
        }
        return best
    }

    func testAnyDayAtAll() {
        for seed in 1...runs {
            let d = day(UInt64(seed))
            guard play(d) != nil else { continue }
            let small = shrink(d)
            XCTFail("seed \(seed), \(play(small) ?? "?"). Shortest story:\n  cap on\n  " + small.events.map(\.description).joined(separator: "\n  "))
            return
        }
    }

    /// Whatever bytes arrive, whenever they arrive, the app doesn't crash, never sends anything but
    /// the commands it is meant to, and never asks for more than 10 minutes.
    func testAnyBytesAtAll() {
        var r = SeededRandom(seed: 7)
        for _ in 0..<runs * 5 {
            var phone = PhoneMachine(), now = Date(timeIntervalSince1970: 1_798_330_000)
            for _ in 0..<60 {
                now += Double(r.next() % 20)
                let input: PhoneMachine.Input
                switch r.next() % 12 {
                case 0: input = .tapStart
                case 1: input = .linkReady
                case 2: input = [.tapPause, .tapResume, .tapEnd, .linkDown, .linkFailed("x")][Int(r.next() % 5)]
                case 3: input = .tick
                default:
                    var bytes = (0..<Int(r.next() % 14)).map { _ in UInt8(truncatingIfNeeded: r.next()) }
                    if r.chance(0.9) { bytes.insert(Array("CAORBFMNJ".utf8)[Int(r.next() % 9)], at: 0) }
                    if r.chance(0.6), bytes.count > 1 { bytes = [bytes[0]] + bytes.dropFirst().prefix(2).map { ($0 % 10) | (($0 / 16 % 2) << 4) } }
                    input = .linkData(Data(bytes))
                }
                for case let .write(d) in phone.handle(input, now: now) {
                    XCTAssertTrue(Self.isKnownCommand(d), "sent \([UInt8](d))")
                }
                XCTAssertTrue((0...600).contains(phone.remaining(at: now)))
            }
        }
    }

    static func isKnownCommand(_ d: Data) -> Bool {
        if d.count == 5, d.first == UInt8(ascii: "K") { return true }
        let s = String(decoding: d, as: UTF8.self)
        if ["W", "SS", "PP", "J01", "KPHOTONMD"].contains(s) { return true }
        if s.hasPrefix("T"), s.count == 4, let n = Int(s.dropFirst()) { return (1...600).contains(n) }
        return s.hasPrefix("D") && s.count == 11 && Int(s.dropFirst()) != nil
    }

    /// The shrinker itself has to work, or a failure report can't be trusted: break the simulated
    /// cap on purpose (its clock runs at half speed) and expect a short story.
    func testShrinkingFindsAShortStory() {
        World.sabotage = true
        defer { World.sabotage = false }
        guard let d = (1...200).lazy.map({ self.day(UInt64($0)) }).first(where: { self.play($0) != nil }) else {
            return XCTFail("a broken cap went unnoticed")
        }
        let small = shrink(d)
        print("SHRUNK \(d.events.count * 1) events to \(small.events.count): \(play(small) ?? "?"): \(small.events)")
        XCTAssertLessThanOrEqual(small.events.count, 8)
    }
}
