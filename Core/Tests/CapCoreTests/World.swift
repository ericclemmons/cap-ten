import XCTest
@testable import CapCore

/// Two phones and one cap in one room. Messages arrive in order but late, only one phone can hold
/// the cap at a time, and links can break. Every rule in `check` holds after every single event.
final class World {
    enum Who: Int, CaseIterable { case alex, sam }

    /// Makes the cap's clock run at half speed. Proves the rules notice a broken cap.
    static var sabotage = false
    let cap = SimulatedCap()
    private(set) var phones: [PhoneMachine]
    private(set) var now = Date(timeIntervalSince1970: 1_798_330_000)
    private(set) var holder: Who?
    private(set) var story: [String] = []
    /// The chance that the cap ignores a command.
    var deafness = 0.0
    var inRange = true
    var rng = SeededRandom(seed: 1)

    private var mail: [(at: Date, link: Int, toPhone: Who?, data: Data)] = []
    private var linkID = 0
    private var searchEnds: [Date?] = [nil, nil]
    private var downAt: [Date?] = [nil, nil]
    private var lastAsk = [Date.distantPast, Date.distantPast]
    private var litAtLastAsk = 0
    private var disagreeing = 0
    private(set) var broken: String?

    init() { phones = [PhoneMachine(), PhoneMachine()]; cap.slowClock = Self.sabotage }

    // MARK: Things people do

    func start(_ w: Who) { say("\(w) taps Start"); asked(w); send(.tapStart, w) }
    func pause(_ w: Who) { say("\(w) taps Pause"); send(.tapPause, w) }
    func resume(_ w: Who) { say("\(w) taps Resume"); asked(w); send(.tapResume, w) }
    func end(_ w: Who) { say("\(w) taps End"); send(.tapEnd, w) }
    func capOn() { say("cap goes on a head"); fromCap(cap.putOn()) }
    func capOff() { say("cap comes off"); fromCap(cap.takeOff()) }
    func losesLink() { guard let h = holder else { return }; say("\(h) loses the link"); cut() }
    func relaunch(_ w: Who) {
        say("\(w)'s app is killed and reopened")
        if holder == w { cap.disconnect(); holder = nil; linkID += 1 }
        searchEnds[w.rawValue] = nil; downAt[w.rawValue] = nil
        phones[w.rawValue] = PhoneMachine(sessions: phones[w.rawValue].sessions, open: phones[w.rawValue].open)
        run(phones[w.rawValue].launched(now: now), w)
    }
    func wait(_ seconds: Int) {
        for _ in 0..<seconds where broken == nil {
            now += 0.5; deliver(); now += 0.5
            fromCap(cap.advance(1))
            if holder != nil, cap.hangsUp { say("  cap hangs up"); cut() }
            deliver()
            for w in Who.allCases {
                if let at = downAt[w.rawValue], now >= at { downAt[w.rawValue] = nil; send(.linkDown, w) }
                if let ends = searchEnds[w.rawValue] {
                    if holder == nil, inRange { join(w) }
                    else if now >= ends { searchEnds[w.rawValue] = nil; send(.linkFailed("not found"), w) }
                }
                send(.tick, w)
            }
            check()
        }
    }

    subscript(_ w: Who) -> PhoneMachine { phones[w.rawValue] }
    func phase(_ w: Who) -> Phase { self[w].engine.phase }
    func count(_ w: Who) -> Int { self[w].sessions.count }

    // MARK: Plumbing

    func say(_ s: String) { story.append("\(Int(now.timeIntervalSince1970) - 1_798_330_000)s \(s)") }
    private func asked(_ w: Who) { lastAsk[w.rawValue] = now; litAtLastAsk = cap.litSeconds }
    private func send(_ i: PhoneMachine.Input, _ w: Who) {
        let before = phase(w)
        let out = phones[w.rawValue].handle(i, now: now)
        if phase(w) != before { say("  \(w): \(before) -> \(phase(w))") }
        run(out, w)
    }
    private func run(_ commands: [PhoneMachine.Command], _ w: Who) {
        for c in commands {
            switch c {
            case .openLink: searchEnds[w.rawValue] = now + 20
            case .closeLink:
                searchEnds[w.rawValue] = nil
                if holder == w { cut() }
            case let .write(d):
                guard holder == w else { continue }
                if d.first == UInt8(ascii: "T"), now.timeIntervalSince(lastAsk[w.rawValue]) > 150 {
                    broken = "\(w)'s phone changed the cap's timer although nobody had asked it to"
                }
                mail.append((now + 0.2, linkID, nil, d))
            }
        }
    }
    private func join(_ w: Who) {
        holder = w; linkID += 1; searchEnds[w.rawValue] = nil
        say("  \(w) connects")
        send(.linkReady, w)
        fromCap(cap.connect())
    }
    private func cut() {
        guard let h = holder else { return }
        holder = nil; linkID += 1; cap.disconnect(); downAt[h.rawValue] = now + 0.3
    }
    private func fromCap(_ out: [Data]) {
        guard let h = holder else { return }
        for d in out { mail.append((now + 0.2, linkID, h, d)) }
    }
    private func deliver() {
        while let i = mail.firstIndex(where: { $0.at <= now }) {
            let m = mail.remove(at: i)
            guard m.link == linkID else { continue }
            if let w = m.toPhone { send(.linkData(m.data), w) }
            else if deafness == 0 || rng.chance(1 - deafness) { fromCap(cap.write(m.data)) }
        }
    }

    // MARK: Rules that must always hold

    private func check() {
        if cap.litSeconds - litAtLastAsk > 640 { broken = "the lights stayed on over 10 minutes after one request" }
        if count(.alex) + count(.sam) > cap.finishes { broken = "more sessions counted than the cap finished" }
        for w in Who.allCases where phase(w) == .starting && now.timeIntervalSince(lastAsk[w.rawValue]) > 150 {
            broken = "\(w) was starting long after anyone asked"
        }
        // What the screen says must match the cap, give or take the time a message needs.
        var agree = true
        if let h = holder, phase(h) == .running {
            agree = cap.running && abs(self[h].engine.remaining(at: now) - cap.remaining) <= 3
        } else if let h = holder, case .paused = phase(h) { agree = !cap.running }
        disagreeing = agree ? 0 : disagreeing + 1
        if disagreeing > 65 { broken = "the screen and the cap disagreed for over a minute" }
    }
}

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
    mutating func chance(_ p: Double) -> Bool { Double(next() % 10_000) < p * 10_000 }
}
